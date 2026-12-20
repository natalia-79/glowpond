# GlowPond

A cozy lotus pond for slow evenings. Set a gentle daily goal, breathe along with the lotus, and watch your personal lotus bloom.

**Live:** https://natalia-79.github.io/glowpond/

## Features

- **Painterly pond:** misty sage-teal water, layered moss lily pads, cream and blush lotus blossoms, drifting lantern fireflies, and soft golden ripples wherever you tap the water.
- **My Lotus goal-setting:** open **My Lotus** (or tap the status pill under the title) to write a personal intention, pick a suggestion chip, and choose a daily calm target of 5, 10, 15, 20 or 30 minutes.
- **Personal lotus and goal ring:** your lotus sits in the centre of the pond inside a golden progress ring that fills with today's calm minutes. It opens through six stages: Resting Bud, Awakening, Unfurling, Blooming, Full Bloom and Radiant. Reaching the goal sets off a soft firefly bloom.
- **Progress that remembers:** today's minutes, intention, target, scene and daily streak are saved in your browser. A new day starts fresh, and the streak grows for each consecutive day you reach your goal.
- **Tend Lotus:** add a calm minute for time spent away from the screen, or use **Complete Goal** to finish today's goal. Today's progress can be reset at any time.
- **Guided breathing:** **Breathe** shows a gentle cue, *Inhale softly (4s)*, *Hold gently (2s)*, *Exhale slowly (6s)*, while the lotus petals open and relax in time.
- **Cozy sound mixer:** a warm pentatonic pad, soft filtered rain and brook, and occasional wind-chime notes, each with its own slider in **Mixer**.
- **Scenes:** **Scene** cycles through the Painterly Pond (no video), three pond videos, and Dawn, Afternoon, Dusk and Moonlit moods. Without a chosen mood, the pond follows the time of day. If a video cannot load, the painterly pond stays visible.
- **First visit hint:** a small note explains how to send ripples and where to set a goal, then fades away.
- Responsive on mobile and desktop, fullscreen support, installable as a web app, and ready for Capacitor builds.

## Quick start (web)

```bash
cd glowpond
npx serve web
```

Open the local URL. Tap the water, open **My Lotus** to set your goal, and try **Breathe**, **Mixer** and **Scene**.

## Project layout

```
web/
  index.html        page structure and panels
  css/style.css     cozy lantern-lit theme
  js/pond.js        pond rendering, lotus goals, breathing, sound and scenes
  manifest.json     web app manifest
```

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

## License

MIT
