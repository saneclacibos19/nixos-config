{
  lib,
  runCommand,
  fetchurl,
  python3,
  nodejs,
  unzip,
}:

let
  source = lib.cleanSourceWith {
    src = ./.;
    filter = path: _: baseNameOf path != "__pycache__";
  };
  upstream = fetchurl {
    url = "https://addons.mozilla.org/firefox/downloads/file/5175215/darkreader-4.9.134.xpi";
    hash = "sha256-cAYzOVqi9jmhvtQlPicwnrZ280bVmbCuK3oEUyMuCuw=";
  };
in
runCommand "noctalia-reader-4.9.134.2"
  {
    nativeBuildInputs = [
      python3
      nodejs
      unzip
    ];
    meta = {
      description = "Dark Reader with the existing Noctalia system palette";
      license = lib.licenses.mit;
    };
  }
  ''
    export PYTHONDONTWRITEBYTECODE=1
    unzip -q ${upstream} -d upstream
    python3 ${source}/build.py upstream "$out/noctalia-reader.xpi"
    export NOCTALIA_XPI="$out/noctalia-reader.xpi"
    python3 -m unittest discover -s ${source} -p 'test_*.py'
    node ${source}/test_extension.cjs upstream
    node --check upstream/background/index.js
    node --check upstream/inject/index.js
  ''
