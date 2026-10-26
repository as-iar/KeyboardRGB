-- Keyboard RGB: turns the music lighting on or off (see rgb.sh).
set r to do shell script quoted form of (POSIX path of (path to application support from user domain) & "KeyboardRGB/rgb.sh") & " toggle 2>/dev/null"
if r ends with "on" then
	display notification "Music lighting on" with title "Keyboard RGB"
else if r ends with "off" then
	display notification "Music lighting off" with title "Keyboard RGB"
else
	display notification "Couldn't reach the keyboard. Check the USB cable and that the switch is on wired." with title "Keyboard RGB"
end if
