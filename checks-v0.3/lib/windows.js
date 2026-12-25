// Lists the windows of one process (by pid) as JSON: layer, onscreen, bounds. Needs no permission.
ObjC.import('CoreGraphics');
ObjC.import('Foundation');
function run(argv) {
  var list = $.CGWindowListCopyWindowInfo($.kCGWindowListOptionAll, 0);
  var arr = ObjC.deepUnwrap(ObjC.castRefToObject(list)) || [];
  var out = [];
  for (var w of arr) {
    if (String(w.kCGWindowOwnerPID) === argv[0]) {
      out.push({layer: w.kCGWindowLayer, onscreen: !!w.kCGWindowIsOnscreen, bounds: w.kCGWindowBounds});
    }
  }
  return JSON.stringify(out);
}
