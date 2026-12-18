# EZ Trading Computers: log collector

`collect-logs.ps1` gathers Windows logs for an EZ support case. It strips personal information and leaves no logs behind on the PC.

## Run it

1. Click **Start**, type `powershell`, right-click **Windows PowerShell**, choose **Run as administrator**, click **Yes**.
2. Paste this line and press Enter:

```powershell
irm https://raw.githubusercontent.com/kmmdev27/ez-support-tools/main/collect-logs.ps1 | iex
```

If an older PC says it "could not create SSL/TLS secure channel", use this line instead:

```powershell
[Net.ServicePointManager]::SecurityProtocol = 'Tls12'; irm https://raw.githubusercontent.com/kmmdev27/ez-support-tools/main/collect-logs.ps1 | iex
```

If the window is not running as Administrator, the script says so and offers to open an Administrator window for you, carrying the same options over. It never closes the window or fails silently.

At the start it asks whether an EZ technician is connected. Answer **Y** during a TeamViewer session, or **N** if the customer is doing it alone. To skip the question, add `-Tech` or `-Customer` (see the options below).

## Reference ID

Each run gets a random reference such as `EZ-7KQ4M2`. It is shown on screen, included in the file name (`EZ-Logs-EZ-7KQ4M2.zip`) and written inside the summary files. Nothing about the PC, its hardware or the person goes into it. The letters avoid 0/O and 1/I/L so it can be read over the phone.

- **Tech in a session:** put the reference in the ticket, or pass the ticket number instead, for example `-Reference` followed by the ticket number.
- **Customer alone:** they put the reference in the email subject.

## Where the file goes, and cleanup

The zip is saved only on the desktop (the Public Desktop, so it shows up whichever account is signed in). Temporary files are built in the Windows temp folder and removed as soon as the zip is made. Nothing is stored anywhere else on the PC.

At the end, the script asks for **D** to delete the zip once it has been copied or emailed. If the customer closes the window instead, the zip stays on the desktop until they delete it.

## Customer on their own (no session)

In the instructions you email to the customer, include the command and your support address. The script itself contains no email address. When the customer answers **N**, the script finishes by:

- opening File Explorer with the zip highlighted (it is also on their desktop), and
- printing plain steps: open your email the usual way (Gmail, Outlook.com, etc.), send it to the EZ support address from the email EZ sent you, put the reference in the subject, attach the highlighted file, add your name, phone, order or ticket number and what is happening, then send.

It does not open a mail app, because many customers use webmail and a PC with no mail app set up shows a confusing app picker.

To show the address on screen and copy it to the clipboard, the instructions you send can use this longer command (with your address):

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/kmmdev27/ez-support-tools/main/collect-logs.ps1))) -Customer -SendTo you@example.com
```

Email services reject large attachments (Gmail's limit is about 25 MB including encoding). If the zip is over 18 MB, the script rebuilds it without crash dumps. If it is still too big, it tells the customer to email without the file so EZ can arrange a remote session.

## Options

Options need the longer form of the command:

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/kmmdev27/ez-support-tools/main/collect-logs.ps1))) -IssueStart 2026-11-20 -Tech
```

| Option | What it does |
|---|---|
| `-Days 14` | Days to look back (default 14, max 365) |
| `-IssueStart yyyy-mm-dd` | Look back from the day an ongoing issue began instead of today |
| `-Reference text` | Use a ticket number instead of a random reference (letters, digits and dashes) |
| `-Tech` | Technician is connected: skip the question |
| `-Customer` | Customer is alone: show the emailing steps, and keep the file under 18 MB |
| `-SendTo address` | Customer mode: show this address and copy it to the clipboard |
| `-NoDumps` | Leave crash minidumps out |
| `-NoRedact` | Keep personal info. Only for EZ's own test machines |

## What's in the zip

| File | Contents |
|---|---|
| `summary.txt` | Reference, Windows version and build, last boot, event counts, a "worth a look" list (unexpected shutdowns, blue screens, WHEA hardware errors, disk errors, display driver resets, app crashes and hangs, update failures, time sync), and the top 20 error sources |
| `summary.json` | The same, machine-readable |
| `system.log`, `application.log` | Every event in the window, oldest first, one line each: `date time PC Level Provider[pid]: (Event ID) message` |
| `Minidump\` | Crash minidumps from inside the window only |

## Personal info removed

Before anything is written, each log line is scrubbed:

| Found | Replaced with |
|---|---|
| PC name, domain name | `[PC]`, `[DOMAIN]` |
| Windows user names, full names, profile folder names, registered owner | `[USER]` |
| Anything after `C:\Users\` in a path | `C:\Users\[USER]` |
| Email addresses | `[EMAIL]` |
| User SIDs (S-1-5-21-…) | `[SID]` |
| Public IP addresses (home/LAN addresses like 192.168.x.x are kept) | `[IP]` |
| Saved Wi-Fi network names | `[WIFI]` |

Limits: minidumps are memory snapshots and can't be scrubbed (use `-NoDumps` if that matters). Names that only appear inside free text the script can't recognize, such as a file named after a person outside the Users folder, can slip through.

## What it will not do

It is read-only. It changes no settings, installs nothing, restarts nothing, and fixes nothing. It is safe to run while trading software is open. It sends nothing anywhere; the file only leaves the PC when a tech copies it or the customer emails it.

If it refuses to run, it says why and how to fix it. The cases it checks are: not Windows, PowerShell locked down by security software, PowerShell older than 5.1, not Administrator, Event Log service stopped, and less than 500 MB free.
