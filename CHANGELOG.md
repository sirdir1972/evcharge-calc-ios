# Changelog

## [1.3.1] - 2026-12-10 (build 4)

Brings the iOS app to the same state as Android 1.3.1.

- Vehicle status page (info button next to the car's charge level and next to the vehicle in Settings): battery and charging, mileage, charge mode, locks, tyre pressure, climate, location and vehicle details. Only values the car actually reports are shown.
- Reads the car's charge level (at most once a minute) and the charger limit again whenever the app returns to the foreground. A manually entered charge level is kept unless the car reports a new value.

## [1.3] - 2026-12-09 (build 3)

Brings the iOS app to the same state as Android 1.3.

- Optional My Renault sign-in in Settings: reads the current charge level from the car on app start or on demand. The value can still be changed manually. The sign-in is kept in the Keychain on this device only (not in backups); the password is never stored.
- Clearer charger limit texts: “Currently set on charger” with a reload button, and the calculated value on the “Set … kWh limit” button. Limits are sent to 0.01 kWh, matching the displayed value.
- go-e connection status is translated, including refused and timeout errors.
- Numbers use the decimal separator of the selected app language; decimal fields accept both comma and point.
- New app icon: a charge gauge with a lightning bolt.

## [1.2] (build 2)

- Display the configured go-e Charger energy limit and verify each energy-limit update.
