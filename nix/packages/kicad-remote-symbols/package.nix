{
  callPackage,
  kicad,
}:

kicad.override {
  callPackage =
    fn: args:
    let
      drv = callPackage fn args;
    in
    if (drv.pname or null) == "kicad-base" then
      drv.overrideAttrs (old: {
        patches = old.patches ++ [ ./remote-symbol-handshake.patch ];
      })
    else
      drv;
}
