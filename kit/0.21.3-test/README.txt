PTECH VITALWATCH 0.21.3, BETA (TEST VERSION)

PTech VitalWatch was called PTech Care Link. The installer keeps the PC ID and visits. Reconnect after replacing a one-account copy.
It is its own program, separate from PTech Triage.
Not run on real Windows yet. Try it on one of the shop's own PCs, not a customer's.

YOU NEED
- 64-bit Windows 10 or 11 and administrator approval to install or remove.
- Nothing else. Python is built into the program.

INSTALL
1. Right-click the zip and choose Extract All.
2. In the unzipped folder, double-click "Install VitalWatch.bat".
   Approve the Windows administrator prompt only for a trusted kit from the shop.
3. VitalWatch starts by itself. Look for the blue link icon by the clock.
   Windows often hides new icons: click the ^ arrow next to the clock, then drag the icon onto the taskbar.

Install once for this PC. VitalWatch starts with Windows, even before anyone signs in.
Anyone using the PC can read the warnings and request help. Turning off the Windows support
warning affects everyone. Closing the icon leaves the watcher running. The icon stays closed until
you choose PTech VitalWatch in the Start menu or sign in again.
If the icon says the watcher is offline, current readings are unavailable until it starts again.

USING IT
- Click the icon: opens VitalWatch's window. Closing the window leaves VitalWatch running.
- Right-click the icon: Open VitalWatch, Get Help, Connect to the shop..., Check for Updates, Save Diagnostic Report,
  Close VitalWatch.
- Connect to the shop...: if this PC is not connected yet, type the 8-character code Perrone Technologies gives you
  (with or without the dash, upper or lower case). You can also use the Connect to the shop... button in the window.
- Get Help: when the shop has connected this PC, the window opens with the phone number and a box for a
  short message (up to 500 letters). Send passes it to the shop's Front Desk. When not connected, Get Help
  shows the shop's phone number, as before.
- The window says "Connected to Perrone Technologies" or "Not connected".
- A green dot means nothing needs a look. An amber dot means something does.
  A blue badge with a white down arrow means VitalWatch is updating. Point to it to see the new version.

ALWAYS RUNNING AND QUIET
- VitalWatch starts quietly in the background when you sign in to Windows (no window opens, no second copy).
- A Windows startup task runs the watcher and restarts it if necessary.
- Once connected, it checks in with Front Desk regularly even when everything is fine (every 15 minutes for updates,
  and at least every 4 hours for warnings). When the internet is down it retries quietly later. It keeps its connection
  key across restarts and Windows updates, and only forgets it if Front Desk actually disconnects this PC.
- It stays quiet: no sounds, and no pop-ups for routine check-ins or automatic updates. It shows a silent pop-up of its
  own when something needs a look (never a Windows notification).

TRY THE POP-UPS
Open the window and press one of the buttons under "Show a pop-up". Each warning has one; the battery has one for each
level. Test pop-ups never send a help request to Front Desk, a test "Restart now" restarts nothing, and a test "Don't
show this again" is not remembered. On a real warning, the blue button asks the shop
for help naming the warning (or shows the shop's phone number if the request cannot be queued).
A request for a scan does not reserve an appointment.

DRIVE TEMPERATURE AND WEAR
- The watcher asks Windows for drive temperature, wear and hours for the shop's snapshot.
  Some hardware cannot report all three. No separate drive helper is needed.

WHAT VITALWATCH WATCHES
- At startup and every 6 hours, VitalWatch asks Windows if an internal drive is in trouble.
  Back up your files promptly if warned. USB drives and removable media are excluded.
- At startup and every 30 minutes it checks Microsoft Defender for active or quarantined threats
  detected in the last 7 days. Choose Book a scan to ask the shop for a virus scan and cleanup.
  It also quietly records when real-time protection is off and no other antivirus is registered.
- Some PCs restrict these checks or lack the sensors. Save Diagnostic Report shows which checks
  worked. VitalWatch does not scan files itself.
  No drive identifiers, threat names or file paths go to the shop.
- VitalWatch shows its own silent pop-ups. Use the blue button to ask the shop for help.
- Memory 95% full or more for 30 minutes. More memory may help. You decide whether to upgrade.
- Graphics card 90 C or more for 10 minutes, if the PC reports its temperature.
- Processor heat: not watched because a special driver is needed. Only the test button shows that pop-up.
- The ones above: the same one at most once a day unless drive or virus trouble gets worse.

Also watched, from Windows' own records (a short check 90 seconds after start and every 15 minutes; the processor,
idle time and battery charge every 15 seconds). The last column is how often the same pop-up can come back.
- Drive almost full: C: under 10% and under 15 GB free for 1 hour; urgent under 5% or 5 GB.       Every 3 days, urgent daily.
- Blue screen: a new one; urgent after 2 in 7 days.                                               At most once a day.
- Drive errors: 3 or more in 7 days, USB drives left out.                                         Every 3 days.
- Firewall off for 1 hour. Another company's firewall that is on counts as on.                    Every 3 days.
- A device not working for 3 days (not one you turned off or unplugged).                          Weekly.
- A program that crashed 5 or more times in 7 days.                                               Weekly per program.
- Busy (over 90%) for 30 minutes while nobody touched the keyboard or mouse.                      Daily.
- Switched off without shutting down, twice in a day or 3 times in 7 days. A flat battery
  does not count.                                                                                 Every 3 days.
- Battery worn: 80% of new is only reported; 60% monthly; 50% every 2 weeks; 30% or failed weekly.
- Windows past Microsoft's end of support. "Don't show this again" turns it off on this PC for
  good; the shop still sees it.                                                                   Monthly.
- A restart Windows has been waiting for 7 days or more. "Restart now" asks first and can be
  cancelled for 60 seconds.                                                                       Every 2 days.
- On battery and getting low: "Plug in your charger". Stays on this PC, never sent.               Once each time.
All pop-ups wait while a game, video or presentation fills the screen. The shop is told the warning's name, how often,
and at most a device type ("Wi-Fi adapter"), a program's file name, a battery level or how urgent it is.

UPDATES
VitalWatch checks with the shop's Front Desk about 2 minutes after it starts and every 15 minutes after that, and
puts approved updates on quietly. It only installs an update when this PC is connected to Front Desk and Front Desk
approved that exact file (matching size and SHA-256 checksum). All installations also require the
shop's release signature. Builds without a verification key cannot update.
If this PC is not connected to Front Desk, VitalWatch does not update and says so in its window and diagnostic report.
You can also right-click the icon and pick Check for Updates.
Switching from one account to all users needs a one-time administrator install and reconnection.
After that, the watcher can update itself in the background without another administrator prompt.

IF SOMETHING GOES WRONG
Right-click the icon and pick Save Diagnostic Report. A text file starting "VitalWatch report" appears on the
desktop. It has the version, update status and errors. No customer information.

REMOVE
Windows Settings > Apps > PTech VitalWatch (test version) > Uninstall,
or double-click "Remove VitalWatch.bat" in the unzipped folder.
This also removes the warnings and shop visits VitalWatch has kept on the PC.

STILL A TEST
- "3 times in 7 days" before Triage sees heat or full memory is a suggestion, not decided.
- The shop can connect this PC through Triage, a link or a code. Once connected, the watcher sends warnings,
  Get Help messages and system snapshots. A snapshot includes the PC model and serial number, Windows,
  hardware and security status. It excludes files, screenshots, passwords and account names.

WHERE IT PUTS THINGS
- Program and installer in Program Files\PTech VitalWatch
- Machine data in ProgramData\PTech VitalWatch
- Triage handover in ProgramData\PTech Care Link\Shared
- Each user's window and icon log in AppData\Local\PTech VitalWatch Icon

Licenses for Python and the Inter font are in program\Licenses.txt.
