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

  pendingUpstreamFixes = [
    {
      name = "catalog-editable-component-name.patch";
      url = "https://github.com/FreedomVeiculosEletricos/KiCAD-Prism/commit/c0c53ca0e3b64f0b6dc5704d9581e2e856abbdc0.patch";
      hash = "sha256-bXaITr6w9Yb0wgyUk0xA0k5ZcKaFTWDj0N4AtKz6aGo=";
      frontendHash = "sha256-ZhiLV0+1eZfgh2l8UtOQ+EKolimx43rvDOWjZ9MEOzs=";
    }
    {
      name = "catalog-recreate-deleted-component.patch";
      url = "https://github.com/FreedomVeiculosEletricos/KiCAD-Prism/commit/9f7d0c3cfd7dfe31c012b0bcfad8994a2a41e3cb.patch";
      hash = "sha256-qdk4zwh2v6ytb2H88pVNS02XwIp8zT9VGwuHm+0mxzM=";
      frontendHash = "sha256-MasJOAjxp2Ex7m9nw2gozCbfE5cTWGE5yQHsqwxl8NM=";
    }
    {
      name = "catalog-search-document-skips-empty-fields.patch";
      url = "https://github.com/FreedomVeiculosEletricos/KiCAD-Prism/commit/65dfe7066933e07c32ebc4bd428a434070ff551b.patch";
      hash = "sha256-/HvYkpID+uvIpcr+QD078ViShYBy78DhT1bA1JMjNxw=";
    }
  ];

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
