{
  ecad-viewer,
  lastModifiedDate,
  pyproject-nix,
  ref,
  src,
}:
final: prev:
let
  inherit (prev) lib;

  sources = import ./sources.nix {
    inherit
      ecad-viewer
      lastModifiedDate
      lib
      ref
      src
      ;
  };

  pendingUpstreamFixes = [ ];

  upstreamPatches = map (fix: final.fetchpatch { inherit (fix) hash name url; }) pendingUpstreamFixes;

  frontendPatches = map (
    fix:
    final.fetchpatch {
      inherit (fix) name url;
      relative = "frontend";
      hash = fix.frontendHash;
    }
  ) (lib.filter (fix: fix ? frontendHash) pendingUpstreamFixes);
in
{
  pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
    (pyfinal: pyprev: {
      inline-snapshot = pyprev.inline-snapshot.overridePythonAttrs (_: {
        doCheck = false;
      });

      # KiCad Prism needs a starlette newer than any nixpkgs channel carries.
      starlette = pyprev.starlette.overridePythonAttrs (_: rec {
        version = "1.6.0";
        src = final.fetchFromGitHub {
          owner = "Kludex";
          repo = "starlette";
          tag = version;
          hash = "sha256-Cp6wkRxbDdC+Yf3z4TvRF5xrchJ+PAo36qHbBg+FcXw=";
        };
      });

      kicad-monkey = pyfinal.callPackage ./python-modules/kicad-monkey/package.nix { };
      wn-geometer = pyfinal.callPackage ./python-modules/wn-geometer/package.nix { };
    })
  ];

  ecad-renderer = final.callPackage ./packages/ecad-renderer/package.nix {
    inherit sources;
  };

  kicad-prism-frontend = final.callPackage ./packages/kicad-prism-frontend/package.nix {
    inherit frontendPatches sources;
  };

  kicad-prism-viewer = final.callPackage ./packages/kicad-prism-viewer/package.nix {
    inherit sources;
  };

  prism-kicad = final.callPackage ./packages/prism-kicad/package.nix {
    inherit sources upstreamPatches;
  };

  geometer = final.callPackage ./packages/geometer/package.nix { };

  kicad-remote-symbols = final.callPackage ./packages/kicad-remote-symbols/package.nix { };

  kicad-prism = final.callPackage ./packages/kicad-prism/package.nix {
    inherit pyproject-nix sources upstreamPatches;
  };
}
