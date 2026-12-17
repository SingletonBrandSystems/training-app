# Train for iPhone

A native iPhone app around the Train web app, with a Home Screen and Lock Screen widget.

- **App**: runs the same `index.html` as the website, so every screen, timer and plan update stays the same.
  The page is kept on the phone and opens offline; a newer version on GitHub Pages downloads in the background
  and shows the usual "New version ready" banner.
- **Storage**: the log, in-progress sessions and sync settings live in the app's App Group
  (`group.com.singletonbrandsystems.train`), so the widget can read them. Moving a log over from the web app:
  web app > Progress > Copy log for coach, then in this app Progress > Import a log, paste, Import.
- **Voice coach**: native speech, so the Premium/Enhanced voices downloaded in iPhone Settings work, and
  sound plays with the silent switch on.
- **Sheet sync**: the app posts the log to the Apps Script web app itself. Enter the link and key in Progress
  once (they're not in this repo).
- **Widget** ("Today's training"): small, medium, large and Lock Screen sizes. Shows today's blocks and the
  done count, switches days at midnight, and an empty circle checks a block off without opening the app.
  Tapping a block name opens the app straight into that block.

## Build and install

On a Mac with Xcode (signed in to the developer account) and the iPhone paired:

```sh
cd ios && ./install.sh
```

The script installs XcodeGen if needed, finds the team ID from the Apple Development certificate
(or set `TRAIN_TEAM_ID`), generates `Train.xcodeproj`, builds, and installs on the paired iPhone.
To work in Xcode instead: `TRAIN_TEAM_ID=XXXXXXXXXX xcodegen generate && open Train.xcodeproj`.

Files: `Train/` app (web view host, storage bridge, speech), `TrainWidget/` widget and its check-off
intent, `Shared/` the data both read, `project.yml` the XcodeGen spec.
