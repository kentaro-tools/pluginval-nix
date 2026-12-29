{
  lib,
  stdenv,
  fetchFromGitHub,
  cmake,
  ninja,
  pkg-config,
  rcodesign,
  alsa-lib,
  fontconfig,
  freetype,
  glib,
  ladspa-header,
  libx11,
  libxcursor,
  libxext,
  libxi,
  libxinerama,
  libxrandr,
  libxscrnsaver,
  xvfb-run,
  platforms,
}:
let
  inherit (stdenv.hostPlatform) isDarwin isLinux;

  magicEnumSrc = fetchFromGitHub {
    owner = "Neargye";
    repo = "magic_enum";
    tag = "v0.9.7";
    hash = "sha256-P6fl/dcGOSE1lTJwZlimbvsTPelHwdQdZr18H4Zji20=";
  };

  cli11Src = fetchFromGitHub {
    owner = "CLIUtils";
    repo = "CLI11";
    tag = "v2.6.2";
    hash = "sha256-TcOmx/qUK/w3mO0bDHX+TRxxMwJpaDFQBcpkQj3hz8A=";
  };

  jsonSrc = fetchFromGitHub {
    owner = "nlohmann";
    repo = "json";
    tag = "v3.12.0";
    hash = "sha256-cECvDOLxgX7Q9R3IE86Hj9JJUxraDQvhoyPDF03B2CY=";
  };

  xxHashSrc = fetchFromGitHub {
    owner = "Cyan4973";
    repo = "xxHash";
    tag = "v0.8.3";
    hash = "sha256-h6kohM+NxvQ89R9NEXZcYBG2wPOuB4mcyPfofKrx9wQ=";
  };

  juceSrc = fetchFromGitHub {
    owner = "juce-framework";
    repo = "JUCE";
    tag = "9.0.3";
    hash = "sha256-eB5HvUiKXRAp53EApiX0jGNhXVtt83zD9TaNOhdQIjc=";
  };

  vst3sdkSrc = fetchFromGitHub {
    owner = "steinbergmedia";
    repo = "vst3sdk";
    tag = "v3.7.14_build_55";
    fetchSubmodules = true;
    hash = "sha256-Tyh8InZhriRh2bP9YqaXoVv33CYlwro9mpBKmoPNTfU=";
  };

  # Upstream follows rtcheck's main branch. Pin it at the beta 3 release.
  rtcheckSrc = fetchFromGitHub {
    owner = "Tracktion";
    repo = "rtcheck";
    rev = "c71f03bfc67c6245ffc6889cdb9edc61e5dc8219";
    hash = "sha256-48Qoe7r3ArMoqgJGC6p0b4ZVFb773oVjAM67NNoemtw=";
  };

  x11Libs = [
    libx11
    libxcursor
    libxext
    libxi
    libxinerama
    libxrandr
    libxscrnsaver
  ];
in
stdenv.mkDerivation (finalAttrs: {
  pname = "pluginval";
  version = "2.0.0-beta3";

  src = fetchFromGitHub {
    owner = "Tracktion";
    repo = "pluginval";
    tag = "v${finalAttrs.version}";
    hash = "sha256-OvblSdPpRyA2ISFme+rzpt5H7VXw7mOUrIGihTVnjPE=";
  };

  # rtcheck uses os_unfair_lock, introduced in macOS 10.12.
  # Keep temporary build paths out of the app's RPATH for reproducible builds.
  postPatch = lib.optionalString isDarwin ''
    substituteInPlace CMakeLists.txt \
      --replace-fail 'set (CMAKE_OSX_DEPLOYMENT_TARGET "10.11" CACHE INTERNAL "")' "" \
      --replace-fail 'BUILD_RPATH "@executable_path/../Libraries"' \
                     'BUILD_WITH_INSTALL_RPATH ON INSTALL_RPATH "@executable_path/../Libraries"'
  '';

  strictDeps = true;

  nativeBuildInputs = [
    cmake
    ninja
  ]
  ++ lib.optional isDarwin rcodesign
  ++ lib.optional isLinux pkg-config;

  buildInputs = lib.optionals isLinux (
    [
      alsa-lib
      fontconfig
      freetype
      ladspa-header
    ]
    ++ x11Libs
  );

  # The VST3 SDK checks both the environment and the CMake variable for Xcode.
  env = lib.optionalAttrs isDarwin {
    XCODE_VERSION = "15.3";
  };

  cmakeBuildType = "Release";
  cmakeFlags = [
    (lib.cmakeFeature "CPM_magic_enum_SOURCE" magicEnumSrc.outPath)
    (lib.cmakeFeature "CPM_CLI11_SOURCE" cli11Src.outPath)
    (lib.cmakeFeature "CPM_json_SOURCE" jsonSrc.outPath)
    (lib.cmakeFeature "CPM_xxHash_SOURCE" xxHashSrc.outPath)
    (lib.cmakeFeature "CPM_juce_SOURCE" juceSrc.outPath)
    (lib.cmakeFeature "CPM_vst3sdk_SOURCE" vst3sdkSrc.outPath)
  ]
  ++ lib.optionals isDarwin [
    (lib.cmakeFeature "CPM_rtcheck_SOURCE" rtcheckSrc.outPath)
    (lib.cmakeFeature "XCODE_VERSION" finalAttrs.env.XCODE_VERSION)
  ];

  ninjaFlags = [ "pluginval" ];

  installPhase = ''
    runHook preInstall

    cd "pluginval_artefacts/$cmakeBuildType"
    ${lib.optionalString isDarwin ''
      mkdir -p "$out/Applications" "$out/bin"
      cp -R pluginval.app "$out/Applications/"
      ln -s ../Applications/pluginval.app/Contents/MacOS/pluginval "$out/bin/pluginval"
    ''}
    ${lib.optionalString isLinux ''
      install -Dm755 pluginval "$out/bin/pluginval"
    ''}

    install -Dm644 "$src/LICENSE" "$out/share/licenses/pluginval/LICENSE"
    runHook postInstall
  '';

  postFixup =
    if isDarwin then
      ''
        rcodesign sign "$out/Applications/pluginval.app"
      ''
    else
      # RPATH shrinking can drop paths for libraries JUCE loads via dlopen.
      ''
        patchelf --add-rpath "${lib.makeLibraryPath (x11Libs ++ [ glib ])}" "$out/bin/pluginval"
      '';

  doInstallCheck = stdenv.buildPlatform.canExecute stdenv.hostPlatform;
  nativeInstallCheckInputs = lib.optional isLinux xvfb-run;
  installCheckPhase = ''
    runHook preInstallCheck
    ${lib.optionalString isLinux "xvfb-run -a "}"$out/bin/pluginval" run-tests
    runHook postInstallCheck
  '';

  meta = {
    description = "Cross-platform audio plug-in validator and tester";
    homepage = "https://github.com/Tracktion/pluginval";
    license = lib.licenses.gpl3Only;
    mainProgram = "pluginval";
    inherit platforms;
  };
})
