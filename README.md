# MailTM

<p align="center">
  <img src="Resources/AppIcon.png" width="128" height="128" alt="MailTM icon" />
</p>

A small native macOS client for [mail.tm](https://mail.tm) disposable email. Swift and AppKit, no dependencies, plain-text mail only.

- Inbox on the left (sender, date, subject, preheader), selected message on the right.
- Create and delete addresses, copy address / password with one click, several addresses side by side.
- Checks mail on launch, on window open, on address switch and on a timer. Messages are never written to disk.
- Lives in the Dock and the menu bar.

## Develop

```bash
make run      # kill running instance, rebuild, launch
make build    # compile the .app into build/ (bumps BUILD_NUMBER)
make test     # run the unit tests
make icon     # regenerate AppIcon.icns/.png from Resources/AppIcon.svg
make dmg      # package a DMG
make release 1.2.3
make revoke   # reset permissions and macOS icon/LaunchServices caches
make clean
```

Name, bundle ID, architectures and signing live in [scripts/config.sh](scripts/config.sh). The version is the contents of `VERSION`.

## Layout

```text
Sources/App/
  Main.swift                  entry point
  AppDelegate.swift           lifecycle, menus, notifications
  AppConfig.swift             name / version from Info.plist
  MailService.swift           mail.tm API, accounts, models
  MailWindowController.swift  two-pane inbox window
  StatusBarController.swift   menu bar item
  Faker.swift                 random address names and passwords
Tests/AppTests/               unit tests
scripts/                      build, dmg, release, icon generation
```

## Accounts

Addresses and their passwords are stored in plain text in `~/.local/state/bail/`. mail.tm accounts are disposable, so there is nothing to protect there beyond the inbox itself.

## License

See [LICENSE](LICENSE).
