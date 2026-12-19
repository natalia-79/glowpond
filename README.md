# GlowPond

A soft techno-zen digital lotus sanctuary for relaxation.

Open the pond. Breathe. Chill.

## Features
- Interactive glowing lotus pond (ripples + blooms)
- Soft multi-layer ambient sound (pad, water, chime) with mixer
- Breathing visual sync
- Personal lotus that grows with time spent (saved locally)
- Time-of-day atmospheric shifts
- Responsive mobile + desktop
- Fullscreen
- PWA-ready + Capacitor-ready for iOS / Play Store

## Quick start (web)
```bash
cd glowpond
npx serve web
```
Open the local URL. Click/tap the water. Try Breathe, Mixer, and Fullscreen.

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

## Status
Interactive prototype with core pond, sound mixer, personal lotus growth, and time-of-day atmosphere. Next: richer visuals, shareable moments, and store builds.

## License
MIT
