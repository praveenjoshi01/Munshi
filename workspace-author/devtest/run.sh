#!/bin/bash
M=/Users/praveenjoshi/Code/Code2026/Shastri/workspace-author/build/Munshi.app/Contents/MacOS/Munshi
D=$(cd "$(dirname "$0")" && pwd); T=$(mktemp -d); export MUNSHI_HOME=$T/home; export STUB_LOG=$T/log
cd $T
SHA=$(python3 -c "import hashlib;print(hashlib.sha256(b'hello-model-bytes'*100).hexdigest())")
cat > cat.json <<J
{"version":1,"models":[
{"id":"a","name":"A","file":"a.gguf","url":"http://127.0.0.1:18777/model","sha256":"$SHA","size_bytes":1700,"min_ram_gb":8,"recommended_ram_gb":8},
{"id":"b","name":"B","file":"b.gguf","url":"http://127.0.0.1:18777/model","sha256":"deadbeef","size_bytes":1700,"min_ram_gb":16,"recommended_ram_gb":24},
{"id":"c","name":"C","file":"c.gguf","url":"http://127.0.0.1:18777/missing","sha256":"$SHA","size_bytes":1700,"min_ram_gb":4,"recommended_ram_gb":4}]}
J
export MUNSHI_CATALOG=$T/cat.json
t() { echo "--- $*"; "$@"; echo "[exit $?]"; }
STUB_PORT=18777 python3 $D/stub.py & SP=$!; sleep 0.7
for r in 4 8 16 24; do echo RAM $r; MUNSHI_RAM_GB=$r $M --models; done
export MUNSHI_RAM_GB=16
t $M --download a
t $M --download zz --accept
t $M --download b --accept; ls $MUNSHI_HOME/models
t $M --download c --accept; ls $MUNSHI_HOME/models
t $M --download a --accept; ls -l $MUNSHI_HOME/models
t $M --download a --accept
t $M --use b
t $M --use a; cat $MUNSHI_HOME/settings.json; echo
$M --models
: > $T/log
t $M --fix "   "; cat $T/log
export MUNSHI_ENGINE=http://127.0.0.1:18777
for m in echo wrapped fence quote empty huge err; do kill $SP 2>/dev/null; wait $SP 2>/dev/null; STUB_MODE=$m STUB_PORT=18777 python3 $D/stub.py & SP=$!; sleep 0.6; echo MODE $m; t $M --fix "  teh cat sat  "; done
STUB_MODE=echo; kill $SP; wait $SP 2>/dev/null; STUB_MODE=echo STUB_PORT=18777 python3 $D/stub.py & SP=$!; sleep 0.6
t $M --polish "teh cat"; tail -1 $T/log
MUNSHI_ENGINE=http://example.com t $M --fix hi
unset MUNSHI_ENGINE
echo CHILD; export MUNSHI_ENGINE_BIN=$D/fakeengine.sh
t $M --fix "teh dog"; cat $T/log.args; sleep 0.5; pgrep -f "stub.py --port" || echo "child gone"
kill $SP
rm -rf $T
