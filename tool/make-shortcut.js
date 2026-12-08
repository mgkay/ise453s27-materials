// Make the ISE 453 shortcut (Windows; round 19, card 1): "ISE 453" on the desktop and in the
// Start menu, each starting the dashboard with no window (start.js). The day-one setup runs this
// once, as its last step; running it again replaces the shortcuts, so it also repairs them.
// Optional argument: one folder to put a single shortcut in instead (for testing).
var sh = new ActiveXObject("WScript.Shell");
var fso = new ActiveXObject("Scripting.FileSystemObject");
var here = fso.GetParentFolderName(WScript.ScriptFullName);
var wscript = sh.ExpandEnvironmentStrings("%SystemRoot%") + "\\System32\\wscript.exe";
var icon = here + "\\assets\\ise453.ico";
// SpecialFolders follows a desktop that OneDrive has moved.
var places = WScript.Arguments.length > 0 ? [WScript.Arguments(0)]
                                          : [sh.SpecialFolders("Desktop"), sh.SpecialFolders("Programs")];
var made = 0;
for (var i = 0; i < places.length; i++) {
  if (!places[i] || !fso.FolderExists(places[i])) continue;
  var lnk = sh.CreateShortcut(places[i] + "\\ISE 453.lnk");
  lnk.TargetPath = wscript;
  lnk.Arguments = '//nologo "' + here + '\\start.js"';
  lnk.WorkingDirectory = here;
  lnk.Description = "ISE 453: the course dashboard";
  lnk.IconLocation = (fso.FileExists(icon) ? icon : wscript) + ",0";
  lnk.Save();
  made++;
}
WScript.Quit(made > 0 ? 0 : 1);
