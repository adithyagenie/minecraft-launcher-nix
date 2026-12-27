{
  lib,
  stdenv,
  stdenvNoCC,
  runtimeShell,
  cacert,
  coreutils,
  diffutils,
  jq,
  perl,
  fetchurl,
  copyDesktopItems,
  makeDesktopItem,
  makeWrapper,
  wrapGAppsHook3,
  gobject-introspection,
  jre, # fallback if jdk25 is not supplied; old or modded versions may require Java 8 (https://aur.archlinux.org/packages/minecraft-launcher/#pinned-674960)
  jdk25 ? jre, # current Minecraft Java versions require Java 25
  libx11,
  libxcb,
  libxcomposite,
  libxcursor,
  libxdamage,
  libxext,
  libxfixes,
  libxi,
  libxrandr,
  libxrender,
  libxtst,
  libxscrnsaver,
  zlib,
  bzip2,
  nss,
  nspr,
  fontconfig,
  pango,
  cairo,
  expat,
  alsa-lib,
  cups,
  dbus,
  atk,
  at-spi2-core,
  gtk3-x11,
  gdk-pixbuf,
  glib,
  curl,
  freetype,
  libdrm,
  libgbm,
  libglvnd,
  libpulseaudio,
  libsecret,
  libuuid,
  vulkan-loader,
  systemd,
  xdg-utils,
  flite ? null,
  libXxf86vm ? null,
}:
let
  desktopItem = makeDesktopItem {
    name = "minecraft-launcher";
    exec = "minecraft-launcher";
    icon = "minecraft-launcher";
    comment = "Official launcher for Minecraft, a sandbox-building game";
    desktopName = "Minecraft Launcher";
    categories = [ "Game" ];
  };

  envLibPath = lib.makeLibraryPath [
    curl
    vulkan-loader
    libpulseaudio
    systemd
    alsa-lib # needed for narrator
    flite # needed for narrator
    libXxf86vm # needed only for versions <1.13
  ];

  libPath = lib.makeLibraryPath (
    [
      alsa-lib
      at-spi2-core
      atk
      bzip2
      cairo
      cups
      dbus
      expat
      fontconfig
      freetype
      gdk-pixbuf
      glib
      libdrm
      libgbm
      libglvnd
      libsecret
      gtk3-x11
      nspr
      nss
      pango
      stdenv.cc.cc
      zlib
      libuuid
    ]
    ++ [
      libx11
      libxcb
      libxcomposite
      libxcursor
      libxdamage
      libxext
      libxfixes
      libxi
      libxrandr
      libxrender
      libxtst
      libxscrnsaver
    ]
  );

  coreVersion = "3.47.2";

  # Variables modified by wrapGAppsHook3 or liblauncher that must not leak
  # into external apps opened through xdg-open (e.g. Nautilus).
  sessionEnvVars = [
    "GDK_BACKEND"
    "GDK_PIXBUF_MODULE_FILE"
    "GIO_EXTRA_MODULES"
    "GI_TYPELIB_PATH"
    "GSETTINGS_SCHEMA_DIR"
    "GTK_CSD"
    "JAVA_HOME"
    "LD_LIBRARY_PATH"
    "PATH"
    "XDG_DATA_DIRS"
  ];

  bootstrapSrc = fetchurl {
    url = "https://redstone-launcher.mojang.com/release/v2/objects/724e2eb4ea55c07cd955f07537a06ce9512a5960/minecraft-launcher";
    sha256 = "08jk2lv81mkclinvazfsf6f8bmf1i6d0v7gwq1i3s6sbjkyqw77x";
  };

  core = stdenvNoCC.mkDerivation {
    pname = "minecraft-launcher-core";
    version = coreVersion;

    nativeBuildInputs = [ cacert curl jq coreutils ];

    outputHashMode = "recursive";
    outputHashAlgo = "sha256";
    outputHash = "0fpakrxjk4s1vihzsf6kkd40gvgbp9crvz3xhx3p8dq8zhvibqlx";

    buildCommand = ''
      set -euo pipefail
      export SSL_CERT_FILE=${cacert}/etc/ssl/certs/ca-bundle.crt
      export CURL_CA_BUNDLE=$SSL_CERT_FILE
      export HOME=$TMPDIR
      mkdir -p $out
      curl -fsSL 'https://redstone-launcher.mojang.com/release/v2/packages/1df408588cb9a679698c21e5fa60e1f401512bf5/manifest.json' -o "$TMPDIR/manifest.json"
      jq -r '.files | to_entries[] | select(.value.type == "file") | [.key, .value.downloads.raw.url, .value.downloads.raw.sha1, ((.value.executable // false) | tostring)] | @tsv' "$TMPDIR/manifest.json" |
        while IFS=$'\t' read -r path url sha1 executable; do
          mkdir -p "$out/$(dirname "$path")"
          curl -fsSL --retry 3 -o "$out/$path" "$url"
          printf '%s  %s\n' "$sha1" "$out/$path" | sha1sum -c - >/dev/null
          if [ "$executable" = "true" ]; then
            chmod 755 "$out/$path"
          else
            chmod 644 "$out/$path"
          fi
        done
      find "$out" -type d -exec chmod 755 {} +
    '';
  };
in
stdenv.mkDerivation rec {
  pname = "minecraft-launcher";

  version = coreVersion;

  icon = fetchurl {
    url = "https://launcher.mojang.com/download/minecraft-launcher.svg";
    sha256 = "0w8z21ml79kblv20wh5lz037g130pxkgs8ll9s3bi94zn2pbrhim";
  };

  nativeBuildInputs = [
    makeWrapper
    wrapGAppsHook3
    copyDesktopItems
    gobject-introspection
    perl
  ];

  dontWrapGApps = true;
  dontUnpack = true;
  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall

    install -Dm755 ${bootstrapSrc} $out/opt/minecraft-launcher/minecraft-launcher

    install -D $icon $out/share/icons/hicolor/symbolic/apps/minecraft-launcher.svg

    # Main process loads liblauncher.so from --launcherComponentDir; CEF
    # subprocesses load it from ~/.minecraft/launcher. Both must see the
    # patched copy, so build one core tree with a real liblauncher.so and
    # symlinks to the rest.
    core_dir=$out/share/minecraft-launcher/core
    mkdir -p "$core_dir"
    for src in ${core}/*; do
      name="$(basename "$src")"
      if [ "$name" = "liblauncher.so" ]; then
        install -Dm755 "$src" "$core_dir/$name"
      else
        ln -s "$src" "$core_dir/$name"
      fi
    done

    # Launcher hardcodes /usr/bin/xdg-open; NixOS has no /usr/bin. Keep the
    # string length (system() shell collapses whitespace) and resolve via PATH.
    core_lib="$core_dir/liblauncher.so"
    perl -0777 -pi -e 's{/usr/bin/xdg-open}{"xdg-open" . " " x 9}ge' "$core_lib"
    ! grep -aq '/usr/bin/xdg-open' "$core_lib"

    runHook postInstall
  '';

  preFixup = ''
    patchelf \
      --set-interpreter ${stdenv.cc.bintools.dynamicLinker} \
      --set-rpath '$ORIGIN/'":${libPath}" \
      $out/opt/minecraft-launcher/minecraft-launcher
  '';

  postFixup = ''
    mkdir -p $out/bin $out/libexec $out/share/minecraft-launcher/bin

    # Keep RPATH (not RUNPATH): CEF subprocesses need transitive lib lookup.
    # The patched library lives outside ${core}, so point RPATH at ${core}.
    patchelf --force-rpath --set-rpath '${core}:.:$ORIGIN/' $out/share/minecraft-launcher/core/liblauncher.so

    # Do not create `GPUCache` in current directory
    makeWrapper $out/opt/minecraft-launcher/minecraft-launcher $out/libexec/minecraft-launcher \
      --add-flags "--launcherui --skipUpdate --launcherComponentDir ${placeholder "out"}/share/minecraft-launcher/core" \
      --prefix LD_LIBRARY_PATH : "${libPath}:${envLibPath}" \
      --prefix PATH : ${placeholder "out"}/share/minecraft-launcher/bin:${lib.makeBinPath [ jdk25 xdg-utils ]} \
      --set JAVA_HOME ${lib.getBin jdk25} \
      --chdir /tmp \
      "''${gappsWrapperArgs[@]}"

    # The launcher sets GDK_BACKEND=x11 and GTK_CSD, and the wrapper above
    # modifies PATH/LD_LIBRARY_PATH/GIO/XDG variables. External apps opened via
    # xdg-open should inherit the user's real session environment instead.
    cat > $out/share/minecraft-launcher/bin/xdg-open <<'XDG_OPEN'
#!${runtimeShell}
restore_env() {
  local var="$1"
  local orig="_MC_ORIG_$var"
  if [ "''${!orig+x}" = x ]; then
    if [ "''${!orig}" = __MC_UNSET__ ]; then
      unset "$var"
    else
      export "$var=''${!orig}"
    fi
    unset "$orig"
  fi
}
for var in ${lib.concatStringsSep " " sessionEnvVars}; do
  restore_env "$var"
done
unset -f restore_env
exec ${xdg-utils}/bin/xdg-open "$@"
XDG_OPEN
    chmod +x $out/share/minecraft-launcher/bin/xdg-open

    # CEF subprocesses re-exec `/proc/self/exe` without
    # `--launcherComponentDir`, so the bootstrap expects liblauncher.so and
    # the rest of the static core in $HOME/.minecraft/launcher. Link the
    # patched core tree there before starting the launcher.
    cat > $out/bin/minecraft-launcher <<'WRAPPER'
#!${runtimeShell}
launcher_dir="$HOME/.minecraft/launcher"
${coreutils}/bin/mkdir -p "$launcher_dir"
for src in ${placeholder "out"}/share/minecraft-launcher/core/*; do
  name="''${src##*/}"
  dst="$launcher_dir/$name"
  if [ -e "$dst" ] && [ ! -L "$dst" ]; then
    ${coreutils}/bin/rm -rf "$dst"
  fi
  ${coreutils}/bin/ln -sfn "$src" "$dst"
done

# The upstream launcher downloads a generic Linux JRE for current game
# versions, which cannot run on NixOS (missing /lib64/ld-linux). Point its
# profile-level Java setting at a stable symlink to the Nix JDK instead.
java_link="$launcher_dir/nix-java"
${coreutils}/bin/ln -sfn ${lib.getBin jdk25}/bin/java "$java_link"

profiles="$HOME/.minecraft/launcher_profiles.json"
if [ ! -e "$profiles" ]; then
  ${coreutils}/bin/cat > "$profiles" <<'PROFILES'
{
  "profiles": {
    "8a098f2083c779bf4ef617d21e982e02": {
      "created": "1970-01-02T00:00:00.000Z",
      "icon": "Grass",
      "lastUsed": "1970-01-02T00:00:00.000Z",
      "lastVersionId": "latest-release",
      "name": "",
      "type": "latest-release"
    },
    "e4225914953fd7d3fc20a161843a7a4e": {
      "created": "1970-01-01T00:00:00.000Z",
      "icon": "Dirt",
      "lastUsed": "1970-01-01T00:00:00.000Z",
      "lastVersionId": "latest-snapshot",
      "name": "",
      "type": "latest-snapshot"
    }
  },
  "settings": {
    "crashAssistance": false,
    "enableAdvanced": false,
    "enableAnalytics": true,
    "enableHistorical": false,
    "enableReleases": true,
    "enableSnapshots": false,
    "keepLauncherOpen": true,
    "profileSorting": "ByLastPlayed",
    "showGameLog": false,
    "showMenu": false,
    "soundOn": false
  },
  "version": 6
}
PROFILES
fi

if [ -f "$profiles" ]; then
  tmp="$profiles.nix-tmp.$$"
  if ${jq}/bin/jq --arg java "$java_link" '
    .profiles |= (if type == "object" then
      with_entries(.value |= (if type == "object" and ((.javaDir // "") == "") then .javaDir = $java else . end))
    else . end)
  ' "$profiles" > "$tmp" 2>/dev/null; then
    if ${diffutils}/bin/cmp -s "$tmp" "$profiles"; then
      ${coreutils}/bin/rm -f "$tmp"
    else
      ${coreutils}/bin/mv -f "$tmp" "$profiles"
    fi
  else
    ${coreutils}/bin/rm -f "$tmp"
  fi
fi

for var in ${lib.concatStringsSep " " sessionEnvVars}; do
  if [ "''${!var+x}" = x ]; then
    export "_MC_ORIG_$var=''${!var}"
  else
    export "_MC_ORIG_$var=__MC_UNSET__"
  fi
done
exec ${placeholder "out"}/libexec/minecraft-launcher "$@"
WRAPPER
    chmod +x $out/bin/minecraft-launcher
  '';

  desktopItems = [ desktopItem ];

  meta = with lib; {
    description = "Official launcher for Minecraft, a sandbox-building game";
    homepage = "https://minecraft.net";
    maintainers = with maintainers; [ ryantm ];
    sourceProvenance = with sourceTypes; [ binaryNativeCode ];
    license = licenses.unfree;
    platforms = [ "x86_64-linux" ];
  };

  passthru = {
    inherit core;
    updateScript = ./update.sh;
  };
}
