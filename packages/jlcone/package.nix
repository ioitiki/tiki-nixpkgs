{
  lib,
  stdenv,
  fetchurl,
  appimageTools,
  autoPatchelfHook,
  makeWrapper,
  wrapGAppsHook3,
  alsa-lib,
  atk,
  at-spi2-atk,
  at-spi2-core,
  cairo,
  cups,
  dbus,
  expat,
  gdk-pixbuf,
  glib,
  gtk3,
  libGL,
  libdrm,
  libgbm,
  libnotify,
  libsecret,
  libx11,
  libxcomposite,
  libxdamage,
  libxext,
  libxfixes,
  libxkbcommon,
  libxrandr,
  libxscrnsaver,
  libxtst,
  libxcb,
  nspr,
  nss,
  pango,
  systemd,
  vulkan-loader,
  wayland,
}:

let
  pname = "jlcone";
  version = "1.0.74";

  src = fetchurl {
    url = "https://rs.jlcone.com/static/APP/app_version/jlcone-${version}.AppImage";
    hash = "sha512-24mmIPckIj0qdWn2bjN56YeJ4dQH1jXcphgJ8P+GZgSolIS9nbKrJGHUCGXBgC7x/b22io1pmqcXJWCcZprUFA==";
  };

  appimageContents = appimageTools.extract {
    inherit pname version src;
  };

  glRuntimeLibs = [
    libGL
    libdrm
    libgbm
    vulkan-loader
    wayland
  ];

  runtimeDependencies = glRuntimeLibs ++ [
    alsa-lib
    atk
    at-spi2-atk
    at-spi2-core
    cairo
    cups
    dbus
    expat
    gdk-pixbuf
    glib
    gtk3
    libnotify
    libsecret
    libx11
    libxcomposite
    libxdamage
    libxext
    libxfixes
    libxkbcommon
    libxrandr
    libxscrnsaver
    libxtst
    libxcb
    nspr
    nss
    pango
    stdenv.cc.cc.lib
    systemd
  ];
in
stdenv.mkDerivation {
  inherit pname version;

  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;
  dontWrapGApps = true;

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
    wrapGAppsHook3
  ];

  buildInputs = runtimeDependencies;

  # Electron/Chromium dlopens GL, Vulkan, Wayland, and system tray libraries at
  # runtime, so append them to RUNPATH rather than wrapping in buildFHSEnv.
  # appendRunpaths also covers shared libraries like ANGLE's libGLESv2.so which
  # dlopen native libEGL.so.1 directly.
  inherit runtimeDependencies;
  appendRunpaths = map (pkg: "${lib.getLib pkg}/lib") glRuntimeLibs;

  installPhase = ''
    runHook preInstall

    mkdir -p "$out/bin" "$out/opt/jlcone" "$out/share/applications"
    cp -r ${appimageContents}/. "$out/opt/jlcone/"
    chmod -R u+w "$out/opt/jlcone"

    # Legacy AppRun compatibility libraries target GTK 2 and are unused when
    # invoking the Electron binary directly.
    rm -rf "$out/opt/jlcone/usr/lib"

    install -Dm 444 "$out/opt/jlcone/jlcone.desktop" \
      "$out/share/applications/jlcone.desktop"
    substituteInPlace "$out/share/applications/jlcone.desktop" \
      --replace-fail 'Exec=AppRun --no-sandbox %U' "Exec=$out/bin/jlcone %U"

    install -Dm 444 "$out/opt/jlcone/usr/share/icons/hicolor/256x256/apps/jlcone.png" \
      "$out/share/icons/hicolor/256x256/apps/jlcone.png"

    runHook postInstall
  '';

  preFixup = ''
    makeWrapper "$out/opt/jlcone/jlcone" "$out/bin/jlcone" \
      "''${gappsWrapperArgs[@]}" \
      --unset NODE_OPTIONS \
      --unset NODE_REPL_EXTERNAL_MODULE \
      --prefix XDG_DATA_DIRS : "$out/opt/jlcone/usr/share" \
      --add-flags "--ozone-platform-hint=auto" \
      --add-flags "--enable-features=WaylandWindowDecorations" \
      --add-flags "--enable-wayland-ime=true"
  '';

  passthru = {
    inherit src;
    updateScript = ./update.sh;
  };

  meta = {
    description = "JLCPCB all-in-one desktop client for PCB, PCBA, 3D printing, and CNC orders";
    homepage = "https://www.jlcone.com/";
    license = lib.licenses.unfree;
    mainProgram = "jlcone";
    platforms = [ "x86_64-linux" ];
    hydraPlatforms = [ ];
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
  };
}
