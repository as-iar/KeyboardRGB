-- Keyboard RGB on/off: starts or stops ColorHoster + rgbviz in the background.
set d to quoted form of (POSIX path of (path to home folder) & "Documents/Claude/KeyboardRGB")
if (do shell script "pgrep -x rgbviz >/dev/null && echo on || echo off") is "on" then
	do shell script "pkill -x rgbviz; pkill -x ColorHoster; true"
	display notification "Music lighting off" with title "Keyboard RGB"
else
	do shell script "(cd " & d & " && (pgrep -x ColorHoster >/dev/null || nohup ./ColorHoster --brightness --json ./URX_Core75_VIA.json >colorhoster.log 2>&1 &) && nohup ./rgbviz >viz.log 2>&1 &) >/dev/null 2>&1 &"
	display notification "Music lighting on" with title "Keyboard RGB"
end if
