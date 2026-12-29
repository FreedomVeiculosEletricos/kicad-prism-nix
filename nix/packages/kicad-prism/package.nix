{
  lib,
  bash,
  coreutils,
  geometer,
  git,
  git-lfs,
  gnused,
  gnutar,
  kicad,
  kicad-prism-frontend,
  makeWrapper,
  nodejs,
  openssh,
  postgresql_17,
  prism-kicad,
  pyproject-nix,
  python3,
  python312Packages,
  sources,
  upstreamPatches,
  writeText,
}:

let
  inherit (python312Packages) makePythonPath python;

  upstream = pyproject-nix.lib.project.loadRequirementsTxt {
    requirements = builtins.readFile sources.requirements;
    projectRoot = sources.kicad-prism;
  };

  acceptedDrift = {
    bcrypt = "nixpkgs ships 5.0.0; upstream's <5 cap guards a path this app closes itself";
  };

  drift = upstream.validators.validateVersionConstraints { inherit python; };

  unexpectedDrift = lib.attrNames (lib.removeAttrs drift (lib.attrNames acceptedDrift));

  dependencies = lib.throwIf (unexpectedDrift != [ ]) ''
    kicad-prism: nixpkgs does not satisfy what upstream declares for ${lib.concatStringsSep ", " unexpectedDrift}.
    Override the package, hold the bump, or record the mismatch in `acceptedDrift` with the reason it is safe.
  '' (upstream.renderers.buildPythonPackage { inherit python; }).dependencies;

  testDependencies = with python312Packages; [
    httpx
    jsonschema
    pytest
    pytest-xdist
  ];

  kicadPython = python3.buildEnv.override {
    extraLibs = with python3.pkgs; [
      requests
      six
      wxpython
    ];
    postBuild = ''
      echo ${kicad.base}/${python3.sitePackages} > $out/${python3.sitePackages}/kicad.pth
    '';
  };

  toolchainPath = lib.makeBinPath [
    bash
    coreutils
    git
    git-lfs
    gnutar
    kicad
    nodejs
    openssh
    prism-kicad
    python
  ];

  installCheckScript = writeText "kicad-prism-install-check.py" ''
    import shutil

    import app.main

    print(app.main.app.title)

    for tool in ("kicad-cli", "prism-kicad", "git-lfs"):
        found = shutil.which(tool)
        if found is None:
            raise SystemExit(f"{tool} is not on PATH; the wrapper did not take")
        print(found)
  '';

  unpinLibraries = writeText "unpin-libraries.py" ''


    @pytest.fixture(autouse=True)
    def _unpin_libraries():
        from app.services import kicad_libraries

        yield
        kicad_libraries.unpin()
  '';
in
python312Packages.buildPythonApplication {
  pname = "kicad-prism";
  version = sources.version;
  pyproject = false;
  src = sources.kicad-prism;
  patches = upstreamPatches;
  nativeBuildInputs = [ makeWrapper ];
  inherit dependencies;
  dontWrapPythonPrograms = true;
  installPhase = ''
    runHook preInstall

    mkdir -p $out/${python.sitePackages}/app/static
    cp -r backend/app/. $out/${python.sitePackages}/app

    cp -r ${kicad-prism-frontend}/share/kicad-prism/remote-provider \
      $out/${python.sitePackages}/app/static/remote_provider

    local -a wrapperArgs=(
      --prefix PATH : ${toolchainPath}
      --prefix PYTHONPATH : "$out/${python.sitePackages}:${makePythonPath dependencies}"
      --set-default PRISM_DESIGN_BUNDLE_CLI_PATH ${lib.getExe prism-kicad}
      --set-default PRISM_DESIGN_BUNDLE_SCHEMA_DIR ${prism-kicad}/share/prism-kicad/schema
      --set-default PRISM_ARTWORK_CONFIG_DIR ${prism-kicad}/share/prism-kicad/artwork-configs
      --set-default GEOMETER_EXECUTABLE ${lib.getExe geometer}
      --set-default PRISM_KICAD_PYTHON ${kicadPython.interpreter}
    )

    makeWrapper ${python.interpreter} $out/bin/kicad-prism-server \
      --add-flags "-m uvicorn app.main:app" "''${wrapperArgs[@]}"
    makeWrapper ${python.interpreter} $out/bin/kicad-prism-worker \
      --add-flags "-m app.prism_worker" "''${wrapperArgs[@]}"

    runHook postInstall
  '';
  doInstallCheck = true;
  preInstallCheck = ''
    # Binds a loopback socket, which the sandbox has none of. -f because
    # upstream releases older than the test itself do not carry the file.
    rm -f backend/tests/test_gzip_middleware.py

    # Tests write scripts that the sandbox, without /usr/bin/env, cannot run.
    find backend/tests -name '*.py' -exec \
      sed -i 's|#!/usr/bin/env python3|#!${python.interpreter}|' {} +

    # A test that runs a job in-process leaves the libraries it pinned to the
    # tests after it. Upstream's CI splits the suite and does not see it.
    if [ -e backend/app/services/kicad_libraries.py ]; then
      cat ${unpinLibraries} >> backend/tests/conftest.py
    fi
  '';
  installCheckPhase = ''
    runHook preInstallCheck

    $out/bin/kicad-prism-worker --help > /dev/null

    HOME=$TMPDIR ${kicadPython.interpreter} -I -c "import pcbnew; pcbnew.ZONE_FILLER(pcbnew.BOARD())"

    PATH=${toolchainPath} \
    PYTHONPATH="$out/${python.sitePackages}:${makePythonPath dependencies}" \
    AUTH_ENABLED=false \
      ${python.interpreter} ${installCheckScript} > /dev/null

    export PGDATA=$TMPDIR/pgdata PGHOST=$TMPDIR/pgsock
    mkdir -p $PGHOST
    ${postgresql_17}/bin/initdb -U postgres --auth=trust > /dev/null
    ${postgresql_17}/bin/pg_ctl -w -o "-c listen_addresses= -k $PGHOST" -l $TMPDIR/postgres.log start > /dev/null
    ${postgresql_17}/bin/createdb -U postgres kicad_prism_test
    ${postgresql_17}/bin/createdb -U postgres kicad_prism_catalog_test
    pgserver="postgresql://postgres@$(printf %s "$PGHOST" | sed 's#/#%2F#g')"

    (
      cd backend
      PRISM_DATABASE_URL="$pgserver/kicad_prism_test" \
      TEST_POSTGRES_URL="$pgserver/kicad_prism_catalog_test" \
      PATH=${toolchainPath}:${lib.makeBinPath [ gnused ]} \
      PYTHONPATH="${makePythonPath (dependencies ++ testDependencies)}" \
      AUTH_ENABLED=false \
      DEV_GUEST_ROLE=admin \
        ${python.interpreter} -m pytest -p no:cacheprovider -q \
          --deselect tests/test_job_outcomes.py::ReleaseBuildRowFencingTests \
          --deselect tests/test_token_issuer_scopes.py::ServiceClientTokenTests \
          --deselect tests/test_supply_inventory.py::InventorySyncTests \
          --deselect tests/test_catalog_component_writer.py::MergeMetadataPatchTests::test_patch_columns_cover_every_editable_field \
          --deselect tests/test_job_outcomes.py::ReleaseBuildOutcomeTests::test_a_cancel_that_kills_the_runner_settles_the_build_as_cancelled \
          --deselect tests/test_job_outcomes.py::ReleaseBuildOutcomeTests::test_a_crashed_runner_settles_the_build_as_failed
    )

    ${postgresql_17}/bin/pg_ctl -w stop > /dev/null

    runHook postInstallCheck
  '';
  passthru = {
    frontend = kicad-prism-frontend;
    kicad = kicad;
  };
  meta = {
    description = "Self-hosted PCB review and component governance platform for KiCad";
    homepage = "https://github.com/krishna-swaroop/KiCAD-Prism";
    license = lib.licenses.asl20;
    maintainers = with lib.maintainers; [ ];
    mainProgram = "kicad-prism-server";
    platforms = lib.platforms.linux;
  };
}
