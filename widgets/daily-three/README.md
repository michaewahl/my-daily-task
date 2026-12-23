# Daily Three

Decide what gets your attention tomorrow. In the morning, the iPhone widget shows the approved priorities and a first move for each. The rest of the list stays grouped by category in Claude. Printing is off by default, and scheduled printing uses a Mac.

## Set up the iPhone widget

1. On your iPhone, open a regular chat in the latest Claude app and paste the entire [widget prompt](claude-widget-prompt.txt). Claude's custom widgets are in beta on Pro, Max, and Ultra and require iOS 26.4 or later. [Claude's iPhone widget guide](https://support.claude.com/en/articles/18999074-make-your-own-home-screen-widgets-with-claude-for-ios)
2. Tell Claude what’s on your mind. A few rough to-dos or a short Wispr Flow dictation into the chat is enough to start. Say **Plan today**, make any changes, then say **Stamp it**. This gives you a real plan to check on the Home Screen. [Dictate into Claude with Wispr Flow](https://wisprflow.ai/use-cases/claude)
3. Hold the Home Screen, choose **Edit → Add Widget → Claude**, and add **Widgets** in the medium size. Touch and hold the new widget, tap **Edit Widget**, and choose **Daily Three**. Claude lists these steps after it builds the widget, so follow its version if it differs. If you built the widget on a Mac or the web, open that chat in the Claude app on your iPhone first. For the Lock Screen, touch and hold it, tap **Customize**, add **Widgets** from Claude, then tap it to choose Daily Three. New content usually shows in minutes but can take an hour or more. The date and revision help you spot a stale view. [Claude's widget setup and refresh guide](https://support.claude.com/en/articles/18999074-make-your-own-home-screen-widgets-with-claude-for-ios)
4. Return to that same Claude conversation on your iPhone or Mac for the evening review. Say **Plan tomorrow**, ask for swaps or a lighter day, then **Stamp it** when you're ready. For Monday's plan, review it on Sunday evening.

For the first run, check that approving tomorrow keeps today visible while today's date is current. Look for tomorrow's approved plan after the date changes and the widget refreshes. If Claude shows **Update**, open the app and apply it. Even if you usually plan on the Mac, open Claude on the iPhone at least weekly so chat-fed updates keep coming. [Claude's widget refresh guide](https://support.claude.com/en/articles/18999074-make-your-own-home-screen-widgets-with-claude-for-ios)

## Choose when to review

In the Daily Three chat, ask for an iPhone Reminders alert on the evenings you choose. Try **Set my Daily Three review reminder for 7:45 p.m. Sunday through Thursday** if you plan for the workweek. Check the recurrence in Reminders. The iPhone handles the alert, and Claude drafts the plan when you open the chat and say **Plan tomorrow**. [Claude's iPhone Reminders access](https://support.claude.com/en/articles/11869619-use-claude-with-ios-apps) · [Apple’s reminder settings](https://support.apple.com/guide/iphone/iphec7a1de82/ios)

The chat can be your whole task list. If you already use the Wispr Flow connector in Claude, you can also ask Claude to bring selected action items into the review. [Wispr Flow connector](https://claude.com/marketplace/plugins/wispr-flow)

## Save, share, or print a copy

Say **Share today** for a digital card or **Print today** for a PDF. **Print tomorrow with backlog** includes the categorized list and writing space. Open the PDF on your iPhone, choose **Print** from Share or the file's actions, and select your AirPrint printer on the same network. AirPrint works without a driver install on compatible laser, inkjet, and thermal models. [Claude file creation](https://support.claude.com/en/articles/12111783-create-and-edit-files-with-claude) · [Apple AirPrint guide](https://support.apple.com/en-us/109349)

The Mac helper can also render a paper preview from the fictional example. [Sample 80 mm receipt](examples/receipt-preview.png)

## Enable scheduled printing on a Mac

This is an optional Mac feature. Add the printer in **System Settings → Printers & Scanners**. Use AirPrint when the exact model supports it. For other models, use a macOS queue that can already print a PDF. The helper uses that queue. Thermal roll sizes, printable margins, PDF support, and media settings depend on the model. [Add a printer on Mac](https://support.apple.com/guide/mac-help/add-and-manage-printers-mh14004/mac) · [Check AirPrint compatibility](https://support.apple.com/en-us/102895)

From the repository root, enter the Daily Three folder. The helper builds on macOS 13 or later with Swift 5.9 or later from the macOS Command Line Tools. These commands list the Mac's queues and preview the fictional plan without submitting a print job.

```sh
cd widgets/daily-three
swift run daily-three-print printers
swift run daily-three-print preview --plan examples/approved-plan.json \
  --paper thermal-3 --include-backlog --output /tmp/daily-three-preview.pdf
open /tmp/daily-three-preview.pdf
```

Enable the schedule with the queue name, days, and local time you want. This example uses weekdays at 7:30 a.m. and Letter paper.

```sh
swift run daily-three-print enable --printer Office_Printer --time 07:30 --days weekdays --paper letter
```

`--days` accepts `daily`, `weekdays`, or days such as `mon,wed,fri`. Run `enable` again to change the settings. The Mac's time zone determines when it submits jobs. A user LaunchAgent runs at the selected time and checks again for up to 30 minutes on that date. Keep the Mac logged in, awake for the selected time, and able to reach the printer. Use `swift run daily-three-print status` to see whether today's job was queued. Print Center tracks jobs after the Mac accepts them.

| Paper | `--paper` | Default width |
| --- | --- | --- |
| US Letter | `letter` | 8.5 in |
| A4 | `a4` | 210 mm |
| 2-inch thermal | `thermal-2` | 58 mm |
| 3-inch thermal | `thermal-3` | 80 mm |
| 4-inch thermal | `thermal-4` | 104 mm |

Match the printer's actual media with `--roll-width-mm` or `--roll-length-mm` if needed. The helper sizes roll output to the content by default. If the queue needs a named preset, find it with `lpoptions -p QUEUE -l` and pass it with `--media`. Add `--include-backlog` for a receipt with categorized extras and space to write. [CUPS media options](https://www.cups.org/doc/options.html)

### Get the approved plan to the Mac

In the Daily Three chat, say **Enable print handoff**. After you approve a plan, Claude provides a file named for its date, such as `2026-12-24.json`. Use **Save to Files** to put it in **iCloud Drive → Daily Three → Approved**. The Mac creates the folder when you enable printing with the default inbox. Check `status` after enabling to confirm the background helper could read it. When you approve a later revision, save that file too. The helper uses the highest approved revision, including copies renamed by Files. Say **Enable print handoff with backlog** if you also use `--include-backlog` and want the full list exported. [Set up iCloud Drive on iPhone and Mac](https://support.apple.com/en-us/118443)

To skip the daily Save to Files step, use a connected Google Drive folder that also syncs to the Mac. Choose that local folder with `--inbox "/path/to/approved-folder"` and tell Claude to save or replace each approved file there. Claude may ask permission to upload. Verify the file appears on the Mac after the first approval. [Claude's Google Drive connector](https://support.claude.com/en/articles/10166901-use-google-workspace-connectors)

The helper checks the embedded approval and date, skips drafts and days off, and records the CUPS job ID. A second approval after today's job was submitted stays digital until you print it manually. If the submission outcome is unclear, check Print Center before retrying.

```sh
swift run daily-three-print disable
```

Disabling the schedule stops future Mac submissions. Say **Disable print handoff** in Claude to stop approval file exports too.

## Verify the print helper

From `widgets/daily-three`, run `swift build` and `sh Tests/verify.sh` on macOS. The example and verification fixtures are fictional. The verification uses a test queue in memory.
