# GlowPond

A soft techno-zen digital lotus sanctuary for relaxation.

Open the pond. Breathe. Chill.

## What it is
- Interactive glowing lotus pond
- Soft ambient tone
- Breathing visual sync
- Responsive (mobile + desktop)
- PWA-ready
- Capacitor-ready for iOS and Android app stores

## Quick start (web)
```bash
cd glowpond
npx serve web
```
Open the local URL. Click/tap the water. Try Breathe and Fullscreen.

## App store path (iOS + Android)
This is a static web app prepared for Capacitor.

```bash
npm install
npx cap init GlowPond com.glowpond.app --web-dir web
npx cap add ios
npx cap add android
npx cap sync
npx cap open ios      # Xcode
npx cap open android  # Android Studio
```

Then build and submit through Xcode (App Store) and Android Studio (Play Store).

## Project structure
```
web/
  index.html
  css/style.css
  js/pond.js
  manifest.json
package.json
README.md
```

## Status
Early interactive prototype. Core pond + interaction is live. Next: richer sound layers, personal lotus growth, better assets, and store builds.

## License
MIT
