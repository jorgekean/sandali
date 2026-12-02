# Sandali

A photorealistic full-screen 3D glass hourglass timer for iOS and Android built with Godot 4.7.2 (Mobile renderer). The entire phone screen becomes the inside of the glass vessel, with real-time tilt/shake/flip granular physics, live see-through camera passthrough, photorealistic scenic backdrops, procedural sand-trickle audio, and a hidden tap-to-toggle frosted glassmorphic HUD.

## Features
- **Full-Screen "Phone-as-Hourglass" Optics:** Edge-to-edge superellipse glass vessel with screen-space refraction, chromatic dispersion, curved side bevels, and a thick pinched center neck.
- **Photorealistic Granular Sand:** Dynamic 3D draining funnel (vortex dimple) + receiving conical mound with procedural granular normals, multi-tone palette, tilt-reactive quartz micro-specular sparkle, front-glass contact AO, and multi-layered `GPUParticles3D` sand streams contained inside inner glass colliders.
- **Real-World Physics:**
  - Smooth gravity-driven 0.46s flip tumble (preserves elapsed progress when inverted or flipped)
  - Real-time tilt slope cascading, gyroscope wrist-twist inertia, linear-acceleration shake slosh + loose-grain bursts
  - Auto-pauses when laid dead-flat on a desk; resumes immediately when lifted slightly
  - Motion Lock button below the timer card to keep sand draining steadily while moving
- **Live Camera Passthrough & Scenic Backdrops:** Optional see-through live rear/front camera mode (with lens switcher) or 4 photorealistic 9:16 backdrops (Grass, Mountain, Beach, Rain/Dim) alongside the default dark studio mode.
- **Tap-to-Toggle Glassmorphic HUD:** Hidden on launch; tap anywhere to reveal `MM:SS`, preset pills (`1m`, `3m`, `5m`, `15m`, `30m`, `Custom`), 4 sand & glass themes (Classic Desert Gold, Obsidian Black Sand, Rose Quartz, White Silica), `BG`, `Flip`, `Reset`, `Camera`, `Lens`, and Motion Lock. Auto-hides after 4 seconds.

## Quick Start
```bash
# Desktop preview
godot --path .

# Run headless logic test suite (29 checks)
godot --headless -s res://tests/sim_test.gd

# Export iOS Xcode project
godot --headless --export-debug "iOS" build/ios/Sandali.xcodeproj
```
