# Refresh test

A throwaway app and widget that measure how often macOS lets a WidgetKit widget reload (issue #13).
Nothing here ships.

1. Create `Local.xcconfig` with one line: `DEVELOPMENT_TEAM = <your team identifier>`.
2. Build: `xcodebuild -project RefreshTest.xcodeproj -scheme RefreshTest -configuration Release -derivedDataPath build/dd build`
3. Start: `open -g build/dd/Build/Products/Release/RefreshTest.app --args -run <name> -interval <seconds>`
4. Place "Refresh Test Desktop" on the desktop and "Refresh Test Center" in Notification Center.
5. Stop with `pkill -x RefreshTest`.
6. Print the table with `./results.py [run ...]`. Its first lines say where screenshot readings go.

Logs are in the app group container under `~/Library/Group Containers/`.
