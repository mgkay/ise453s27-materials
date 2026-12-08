// Start the ISE 453 course dashboard with no window (Windows; iteration 8b, round 18 card 4).
// Double-click this file. The page opens in the browser; closing its tab stops the tool, and so
// do fifteen minutes with no page open. The tool's messages go to run\tool.log; start.cmd starts
// it with a console window instead, for troubleshooting.
// What opens: the student's work folder, ISE453\work, found from this file's own place (the tool is
// ISE453\materials\tool, so it is ..\..\work). An argument names a script or folder instead. A
// development checkout has no ..\..\work: there the variable PROTO_FIRST names the script
// (dev-start.cmd sets it), and failing that dev-first.txt beside this file does.
var sh = new ActiveXObject("WScript.Shell");
var fso = new ActiveXObject("Scripting.FileSystemObject");
var here = fso.GetParentFolderName(WScript.ScriptFullName);
var runDir = here + "\\run";
var urlFile = runDir + "\\tool.url", logFile = runDir + "\\tool.log";
var failFile = runDir + "\\tool.failed", startingFile = runDir + "\\tool.starting";
var work = fso.GetAbsolutePathName(here + "\\..\\..\\work");
var first = WScript.Arguments.length > 0 ? WScript.Arguments(0) : fso.FolderExists(work) ? work : sh.Environment("PROCESS")("PROTO_FIRST");
if (!first) first = devFirst();      // a development checkout's last resort (never in the payload)
var TITLE = "ISE 453 course dashboard";
var WAIT_SECONDS = 180;              // a first start compiles, so it can take a minute or more
var popupSeconds = Number(sh.Environment("PROCESS")("PROTO_POPUP_SECONDS")) || 0;   // tests only

function readText(path) {
  try { var f = fso.OpenTextFile(path, 1, false, 0); var s = f.AtEnd ? "" : f.ReadAll(); f.Close(); return s; }
  catch (e) { return ""; }
}
function remove(path) { try { if (fso.FileExists(path)) fso.DeleteFile(path, true); } catch (e) {} }
// dev-first.txt beside this file, in a development checkout only: its first line that is neither
// empty nor a # comment names a script relative to this folder. "" when there is none.
function devFirst() {
  var lines = readText(here + "\\dev-first.txt").replace(/\r/g, "").split("\n");
  for (var i = 0; i < lines.length; i++) {
    var l = lines[i].replace(/^\s+|\s+$/g, "");
    if (!l || l.charAt(0) == "#") continue;
    var p = fso.GetAbsolutePathName(here + "\\" + l);
    return fso.FileExists(p) ? p : "";
  }
  return "";
}
// What Julia said that matters: its first ERROR line and the few after it, else the last n lines.
function gist(path, n) {
  var lines = readText(path).replace(/\r/g, "").replace(/\s+$/, "").split("\n");
  for (var i = 0; i < lines.length; i++) {
    if (/^ERROR/.test(lines[i])) return lines.slice(i, i + 6).join("\n");
  }
  return lines.slice(Math.max(0, lines.length - n)).join("\n");
}
function say(text, icon) { sh.Popup(text, popupSeconds, TITLE, icon); }
// The running tool answers /api/ping with its token: then its page is opened and nothing starts.
function answers(url) {
  var m = /^(http:\/\/127\.0\.0\.1:\d+)\/\?t=([A-Za-z0-9]+)/.exec(url);
  if (!m) return false;
  try {
    var x = new ActiveXObject("WinHttp.WinHttpRequest.5.1");
    x.SetTimeouts(1000, 1000, 1000, 2000);
    x.Open("POST", m[1] + "/api/ping", false);
    x.SetRequestHeader("X-Token", m[2]);
    x.Send("");
    return x.Status == 200;
  } catch (e) { return false; }
}

if (!first) {
  say("There is no work folder to open: this tool is not in an ISE453 folder (ISE453\\materials\\tool), so " + work + " does not exist.", 48);
  WScript.Quit(1);
}
if (!fso.FolderExists(runDir)) fso.CreateFolder(runDir);
var url = readText(urlFile).replace(/\s+/g, "");
if (url && answers(url)) {
  sh.Run(url, 1, false);
  WScript.Quit(0);
}
// Started a moment ago and still starting (a double double-click): its page opens by itself.
if (fso.FileExists(startingFile) && (new Date() - new Date(fso.GetFile(startingFile).DateLastModified)) < WAIT_SECONDS * 1000) {
  WScript.Quit(0);
}
remove(urlFile);
remove(failFile);
fso.CreateTextFile(startingFile, true).Close();
sh.Run('cmd /c ""' + here + '\\src\\serve.cmd" "' + first + '""', 0, false);

var problem = "";
for (var waited = 0; ; waited += 0.5) {
  if (fso.FileExists(urlFile)) break;                      // listening: the tool opens its page itself
  if (fso.FileExists(failFile)) { problem = "Julia stopped before the tool started."; break; }
  if (waited >= WAIT_SECONDS) {
    problem = "The tool has not started after " + WAIT_SECONDS / 60 + " minutes. It may still be preparing its packages; its page opens by itself if it starts.";
    break;
  }
  WScript.Sleep(500);
}
remove(startingFile);
if (problem) {
  var t = gist(logFile, 15);
  say(problem + "\n\nWhat Julia said (all of it is in run\\tool.log):\n\n" + (t || "(nothing)") +
      "\n\nstart.cmd starts the tool in a window that shows everything it says.", 48);
  WScript.Quit(1);
}
WScript.Quit(0);
