{
  addDriverRunpath,
  alsa-lib,
  atk,
  at-spi2-atk,
  at-spi2-core,
  autoPatchelfHook,
  cairo,
  cups,
  dbus,
  dpkg,
  expat,
  fetchurl,
  gdk-pixbuf,
  glib,
  gsettings-desktop-schemas,
  gtk3,
  jq,
  lib,
  libGL,
  libdrm,
  libgbm,
  libnotify,
  libsecret,
  libx11,
  libxcb,
  libxcomposite,
  libxdamage,
  libxext,
  libxfixes,
  libxkbcommon,
  libxrandr,
  makeWrapper,
  nodejs,
  nspr,
  nss,
  pango,
  patchelf,
  stdenv,
  systemd,
  vulkan-loader,
  wayland,
  wrapGAppsHook3,
  writableTmpDirAsHomeHook,
  xdg-utils,
}:

let
  version = "0.3.24";
  acnRevision = "95";
  releaseTag = "%40magnitudedev/cli%40${version}";

  sources = {
    x86_64-linux = {
      debArch = "amd64";
      debHash = "sha256-eufrGJkLBCddeNPNrorzWy0s0Xy89nhpQ83Z9il+Dzo="; # update-script: deb x86_64-linux
      icnArch = "x64";
      icnHash = "sha256-UgNh8EQb9ZcULXDXbqdk7VNv0C5bRF+6BINTvMEkT5c="; # update-script: icn x86_64-linux
      icnNativeBuild = "0.1.0+src.2135cdb09bb47b1138505308"; # update-script: nativeBuild x86_64-linux
    };
    aarch64-linux = {
      debArch = "arm64";
      debHash = "sha256-0MnNlP998J0hSIuP3L0zQDdrWPsm/V1IAJ32B6OfqPU="; # update-script: deb aarch64-linux
      icnArch = "arm64";
      icnHash = "sha256-FeY2RrkwuqxCc9ieIgScL8J+FubIiSU0takvbTXFEI4="; # update-script: icn aarch64-linux
      icnNativeBuild = "0.1.0+src.363baa8ab49398c83953151a"; # update-script: nativeBuild aarch64-linux
    };
  };

  source =
    sources.${stdenv.hostPlatform.system}
      or (throw "magnitude: unsupported platform ${stdenv.hostPlatform.system}");

  debSrc = fetchurl {
    url = "https://github.com/magnitudedev/magnitude/releases/download/${releaseTag}/magnitude-desktop_${version}-${acnRevision}_${source.debArch}.deb";
    hash = source.debHash;
  };

  icnSrc = fetchurl {
    url = "https://github.com/magnitudedev/magnitude/releases/download/${releaseTag}/magnitude-icn-base-linux-${source.icnArch}-gnu.tar.gz";
    hash = source.icnHash;
  };

  runtimeDependencies = [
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
    libGL
    libdrm
    libgbm
    libnotify
    libsecret
    libx11
    libxcb
    libxcomposite
    libxdamage
    libxext
    libxfixes
    libxkbcommon
    libxrandr
    nspr
    nss
    pango
    stdenv.cc.cc.lib
    systemd
    wayland
  ];
in
stdenv.mkDerivation {
  pname = "magnitude";
  inherit version;

  dontUnpack = true;
  dontConfigure = true;
  # Bun single-file executables (resources/magnitude and resources/magnitude-service)
  # lose their embedded JS bundles if stripped or if patchelf appends new segments
  # past Bun's trailing payload.
  dontStrip = true;
  dontPatchELF = true;
  dontAutoPatchelf = true;
  dontWrapGApps = true;

  nativeBuildInputs = [
    addDriverRunpath
    autoPatchelfHook
    dpkg
    makeWrapper
    patchelf
    wrapGAppsHook3
  ];

  buildInputs = runtimeDependencies ++ [
    gsettings-desktop-schemas
  ];

  # Electron dlopens GL/Wayland/secret/notify libraries that are not in DT_NEEDED.
  inherit runtimeDependencies;

  buildPhase = ''
    runHook preBuild

    "$CC" -std=c11 -D_GNU_SOURCE -DNAPI_VERSION=8 -O2 -Wall -Wextra -Werror \
      -fPIC -shared -I"${nodejs}/include/node" \
      "${./desktop-host-shim.c}" -ldl -o desktop-host.node

    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall

    mkdir -p deb-root "$out/bin" "$out/lib" "$out/share"
    # Extract without setuid bits (chrome-sandbox is 4755 in the .deb, which fails
    # inside the Nix build sandbox).
    dpkg-deb --fsys-tarfile "${debSrc}" | tar --no-same-owner --no-same-permissions -xf - -C deb-root

    cp -r deb-root/usr/lib/magnitude-desktop "$out/lib/magnitude-desktop"
    chmod -R u+w "$out/lib/magnitude-desktop"

    # Replace desktop-host.node with the NixOS lease shim wrapping the original addon.
    mv "$out/lib/magnitude-desktop/resources/desktop-host.node" \
      "$out/lib/magnitude-desktop/resources/desktop-host.real.node"
    install -Dm755 desktop-host.node \
      "$out/lib/magnitude-desktop/resources/desktop-host.node"

    # Remove apt/polkit package-manager hooks so Nix manages upgrades cleanly.
    rm -f \
      "$out/lib/magnitude-desktop/launch" \
      "$out/lib/magnitude-desktop/resources/magnitude-install-update" \
      "$out/lib/magnitude-desktop/resources/update-package.json"

    # Bundle and pre-declare the inference engine (ICN) so Magnitude does not try
    # to download an unpatched Linux binary into ~/.magnitude at runtime.
    mkdir -p "$out/lib/magnitude-desktop/icn"
    tar -xzf "${icnSrc}" -C "$out/lib/magnitude-desktop/icn"
    printf '{"schemaVersion":1,"nativeBuild":"%s"}\n' "${source.icnNativeBuild}" \
      > "$out/lib/magnitude-desktop/icn/installation.json"

    cp -r deb-root/usr/share/icons "$out/share/"
    cp -r deb-root/usr/share/applications "$out/share/"
    substituteInPlace "$out/share/applications/magnitude-desktop.desktop" \
      --replace-fail 'Exec=magnitude-desktop' "Exec=$out/bin/magnitude-desktop"

    runHook postInstall
  '';

  preFixup = ''
    makeWrapper "$out/lib/magnitude-desktop/magnitude" "$out/bin/magnitude-desktop" \
      "''${gappsWrapperArgs[@]}" \
      --unset ELECTRON_RUN_AS_NODE \
      --unset NODE_OPTIONS \
      --set MAGNITUDE_DESKTOP_PATH "$out/bin/magnitude-desktop" \
      --set MAGNITUDE_ICN_PATH "$out/lib/magnitude-desktop/icn/installation.json" \
      --prefix PATH : "${lib.makeBinPath [ xdg-utils ]}" \
      --add-flags "\''${NIXOS_OZONE_WL:+\''${WAYLAND_DISPLAY:+--ozone-platform-hint=auto --enable-features=WaylandWindowDecorations --enable-wayland-ime=true --disable-features=Vulkan,VulkanFromANGLE,DefaultANGLEVulkan}}"

    makeWrapper "$out/lib/magnitude-desktop/resources/magnitude" "$out/bin/magnitude" \
      --set MAGNITUDE_DESKTOP_PATH "$out/bin/magnitude-desktop" \
      --set MAGNITUDE_ICN_PATH "$out/lib/magnitude-desktop/icn/installation.json" \
      --prefix PATH : "${lib.makeBinPath [ xdg-utils ]}"
  '';

  postFixup = ''
    # Patch Electron and native helper ELFs with autoPatchelf, but only update
    # PT_INTERP on the Bun single-file executables (resources/magnitude and
    # resources/magnitude-service) so patchelf never appends a large RUNPATH
    # segment past Bun's trailing JS bundle footer.
    dynamic_linker="$(cat "$NIX_CC/nix-support/dynamic-linker")"
    patchelf --set-interpreter "$dynamic_linker" \
      "$out/lib/magnitude-desktop/resources/magnitude" \
      "$out/lib/magnitude-desktop/resources/magnitude-service"

    autoPatchelf -- \
      "$out/lib/magnitude-desktop/magnitude" \
      "$out/lib/magnitude-desktop/chrome_crashpad_handler" \
      "$out/lib/magnitude-desktop/chrome-sandbox" \
      "$out/lib/magnitude-desktop"/lib*.so* \
      "$out/lib/magnitude-desktop/resources/magnitude-command" \
      "$out/lib/magnitude-desktop/resources/desktop-host.node" \
      "$out/lib/magnitude-desktop/resources/desktop-host.real.node" \
      "$out/lib/magnitude-desktop/icn"

    # Magnitude explicitly clears LD_LIBRARY_PATH when spawning magnitude-inference,
    # so CUDA (/run/opengl-driver/lib), Vulkan (vulkan-loader), and the bundled
    # NVRTC runtime ($ORIGIN/../runtime) must all live in its ELF RUNPATH.
    patchelf --add-rpath "\$ORIGIN/../runtime:${lib.makeLibraryPath [ vulkan-loader ]}" \
      "$out/lib/magnitude-desktop/icn/bin/magnitude-inference"
    addDriverRunpath "$out/lib/magnitude-desktop/icn/bin/magnitude-inference"

    patchelf --add-rpath "\$ORIGIN" \
      "$out/lib/magnitude-desktop/icn/runtime/libnvrtc.so.12"
  '';

  doInstallCheck = true;
  nativeInstallCheckInputs = [
    jq
    nodejs
    writableTmpDirAsHomeHook
  ];

  installCheckPhase = ''
    runHook preInstallCheck

    cli_version="$("$out/bin/magnitude" --version)"
    echo "magnitude --version => $cli_version"
    test "$cli_version" = "${version}"

    service_version="$("$out/lib/magnitude-desktop/resources/magnitude-service" version)"
    echo "magnitude-service version => $service_version"
    test "$service_version" = "${version}"

    icn_identity="$("$out/lib/magnitude-desktop/icn/bin/magnitude-inference" version --json)"
    echo "magnitude-inference version --json => $icn_identity"
    test "$(jq -er '.native_build' <<<"$icn_identity")" = "${source.icnNativeBuild}"

    node -e '
      const addon = require(process.argv[1]);
      if (typeof addon.acquireLock !== "function") throw new Error("missing acquireLock");
      if (typeof addon.applicationMemory !== "function") throw new Error("missing applicationMemory");
      addon.adoptInstallationLease();
      const lease = addon.acquireInstallationLease();
      addon.releaseInstallationLease(lease);
    ' "$out/lib/magnitude-desktop/resources/desktop-host.node"

    runHook postInstallCheck
  '';

  passthru.updateScript = ./update.sh;

  meta = {
    description = "Open source local model discovery and inference engine for GPU, RAM, and SSD";
    homepage = "https://magnitude.dev";
    downloadPage = "https://magnitude.dev/download";
    changelog = "https://github.com/magnitudedev/magnitude/releases/tag/@magnitudedev/cli@${version}";
    license = lib.licenses.asl20;
    mainProgram = "magnitude-desktop";
    platforms = builtins.attrNames sources;
    sourceProvenance = with lib.sourceTypes; [ binaryNativeCode ];
  };
}
