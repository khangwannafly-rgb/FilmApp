# Feature update
If this was pasted in chat, first save it as docs/spec/6-features.md.
Read AGENTS.md and docs/STATE.md. This file overrides older specs where they differ.
First tell me what the current code can't support yet. Don't fake anything.
Do ONE step at a time (lists in rounds): short plan -> wait for my OK -> code -> test checklist -> update STATE.md -> stop.

## 1. Modern UI
Clean, minimal, dark; full-screen viewfinder; translucent panels; large clear numbers; one accent color; smooth 120Hz animation. Aperture, shutter, focus and zoom are slim gesture dials with detents, sound and haptics. Lens and film pickers are swipeable card carousels. The viewfinder never shows the film look. Show me 2 mockups and let me pick before coding.

## 2. Lenses
Data-driven: one JSON per lens (focal length, aperture range, min focus, blades, distortion, vignetting, chromatic aberration, flare, bokeh, source camera); adding a lens needs no code.
Real names as text only (no logos or copied artwork); display names stay in JSON so I can rename them.
- Nikon: Nikkor 16/2.8 fisheye, 20/2.8, 28/2.8, 105/2.5
- Canon: FD 50/1.4, FD 85/1.2 L, EF 28-135/3.5-5.6 (zoom)
- Zeiss (Contax): Distagon 28/2.8, Distagon 35/1.4, Planar 50/1.4, Planar 85/1.4, Sonnar 135/2.8
- Leica R: Summicron 35/2, Summilux 50/1.4
- Pentax: SMC Takumar 50/1.4
- Minolta: MC Rokkor 58/1.2
- Olympus: Zuiko 40/2
- Soviet: Helios 44-2 58/2, Jupiter-9 85/2
- Toys: soft focus, plastic lens, pinhole
Cite a source for each lens's specs. Rendering traits without test data = "estimated".
Change lens: press release, twist off, mount (animation + sound). Picker grouped by brand. The loaded film is never affected.
Camera by focal length: under 26mm ultrawide, 26-76mm wide, 77mm+ tele. RAW from physical cameras only. Warn when output is under 3MP.
Add 5 lenses per round, different brands first.

## 3. Free zoom
SLR: the 28-135 zoom lens. Point-and-shoot: continuous 38-90mm (replaces the stepped zoom). Zoom dial or pinch. Wide camera below 77mm, tele from 77mm, no visible jump in the viewfinder.

## 4. Films
If batch 1 (Portra 400, Gold 200, Tri-X 400) hasn't passed acceptance, say so first.
- Kodak color: Portra 160, Portra 800, Ektar 100, UltraMax 400, ColorPlus 200, Pro Image 100
- Kodak slide: Ektachrome E100, Kodachrome 64 (add K-14 process)
- Kodak B&W: T-Max 100, T-Max 400, T-Max P3200
- Cinema: Vision3 50D, 250D, 200T, 500T (add ECN-2 process); CineStill 50D, 400D, 800T
- Fujifilm: C200, Superia X-Tra 400, Pro 400H, Velvia 50, Velvia 100, Provia 100F, Astia 100F, Acros 100 II
- Ilford: Pan F Plus 50, FP4 Plus, HP5 Plus, Delta 100, Delta 400, Delta 3200, XP2 Super (B&W in C-41)
- Others: Agfa Vista 200, Fomapan 100, Fomapan 400, Harman Phoenix 200, Lomography Color Negative 400, LomoChrome Purple
Follow docs/spec/2-film.md data rules; for discontinued stocks use archived official datasheets. If data is missing, ask me; if I approve an estimate, mark the card "approximate".
One JSON per film, no code except new processes. Picker filters by brand, type, ISO. Each card: ISO, type, 24/36 exposures, short description, original box art.
Add 4 per round, the most different looks first, and render them on the same sample image for comparison.
