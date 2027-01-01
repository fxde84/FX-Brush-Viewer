# Krita → Photoshop · ABR 6.2

**English** · [Deutsch](abr-export.de.md) · [User guide](../README.md)

**Experimental from v0.15.0.** FX and an independent reader opened the generated files. Import, restart and painting tests in Photoshop and direct comparison with original brush impressions are pending.

## Pressure and jitter in the development build

For pixel brushes with raster or computed tips, FX checks size, opacity and angle separately. In this example, the minimum diameter is 40%, minimum opacity is 30% and angle jitter is 35%. The preview shows the tip alone. Painting results may differ.

![Minimum pressure settings and angle jitter in the conversion details](screenshots/abr-export-en.png)

| Krita setting | ABR 6.2 |
| --- | --- |
| Size by pen pressure | `szVr` with pressure control and `minimumDiameter` |
| Opacity by pen pressure | `opVr` with pressure control and minimum `Mnm ` |
| Random size per dab | `szVr` with jitter from the lower size factor to 100% |
| Random angle per dab | `angleDynamics` with symmetric jitter as a fraction of a full turn |

Each setting needs a single sensor (`pressure` or `fuzzy`) at full strength with a readable, increasing two-point curve over the entire input range. Size and opacity must end at 100%. Angle jitter requires a curve centered on 50%. The opacity curve can be active even without the `PressureOpacity` switch.

FX marks these transfers as approximate. It omits combined sensors for the same setting, multi-point curves and flow control. Unreadable sensor data leaves an otherwise eligible tip available. For example, a brush combining pressure and randomness for size can still retain separate angle jitter.

## Computed tips from v0.16.0

Raster export is available from v0.15.0. From v0.16.0, FX also supports standard round and elliptical tips from Krita’s Pixel Brush Engine. **Convert to Photoshop…** lets you select both kinds together. For computed tips, FX shows a **simulation**. In the example, an axis ratio of 0.5 becomes 50% roundness. A fade of 0.4 maps to approximately 40% hardness.

![Simulated elliptical tip with 50% roundness and approximate hardness](screenshots/abr-form-en.png)

FX reads the main tip from the pixel brush’s `brush_definition` (`paintbrush`, `auto_brush`, `BrushVersion="2"`). It requires exactly one `circle` generator (`MaskGenerator` with `id="default"` and `spikes="2"`), full density and zero randomness. The diameter (1 to 2,500 px), axis ratio (0.01 to 1), angle and matching horizontal and vertical fade values (0 to 1) must be valid. Rectangles, stars, Gaussian profiles, custom curves and computed tips from other engines remain blocked.

Each shape is stored as a `computedBrush` with diameter, roundness, hardness, angle and spacing. Files containing only computed shapes have an empty `samp` section. Anti-aliasing is omitted. Matching hardness values do not guarantee matching edges in Photoshop.

## What transfers

Each preset gets a separate entry in `desc`. A raster tip references an uncompressed 8-bit mask in `samp` by ID. Identical masks with matching dimensions share a single image block. Presets keep their order, Unicode names and individual settings. FX shows a file name as a fallback for a missing name. Names longer than 4,095 UTF-16 code units are blocked.

| Source | Output |
| --- | --- |
| Single-channel 8-bit GBR | Unchanged opacity values |
| Opaque 8-bit PNG with equal RGB channels | Opacity = 255 − gray value. White becomes transparent. |
| Fixed spacing from 0.01 to 10 | Factor × 100 as a percentage. Automatic or unclear spacing gets a visible 25% fallback. |
| Raster tip size | Longest edge × scale, approximate. Missing scale or a result outside 1 to 2,500 px uses the original edge length. |
| Angle | Radians converted to degrees between −180° and 180°. Rotation direction is unverified. Raster tips default to 0° if the angle is missing. |
| Engine, scatter, masking brushes and textures | Omitted. A smudge brush, for instance, only provides its simplified main tip. |

GIH sequences, SVG, color, PNG transparency, empty masks and unresolved or ambiguous main tips are blocked. FX never substitutes a KPP thumbnail or a pattern for a tip. It uses only embedded data or resources resolved inside the bundle.

This exporter limits each edge to 2,500 px and each ABR to 20,000 presets and 512 MiB. Mask pixels are never resized. Each distinct mask takes width × height bytes plus headers and preset data. FX checks sources using SHA-256, then writes one mask at a time to a temporary file in the destination folder. A confirmed replacement happens only after a successful write. The pack editor retains its ABR v2 export.

## Windows verification

| Selection | Presets in ABR | Distinct masks |
| --- | ---: | ---: |
| Synthetic raster selection | 6 of 11 | 4 |
| Synthetic shapes | 5 of 20 | 0 |
| Mixed selection | 4 of 4 | 1 |
| [Ten Krita reference files](krita-format-check.md) | 68 of 261 | 35 |
| [Collection previously converted from Photoshop to Krita](krita-export.en.md) | 217 of 217 | 88 |

FX and [ag-psd](https://github.com/Agamnentzar/ag-psd/blob/master/src/abr.ts) 34.4.2 read the outputs. Names, order, raster dimensions and SHA-256 hashes of opacity values matched the selected sources. ag-psd confirmed the planned spacing, angle and size values. The synthetic case includes three presets sharing one mask at 1%, 50% and 60% spacing. The return trip checks the Krita data in the bundle. Settings lost during the initial conversion remain lost.

Of 140 computed main tips across the ten reference files, 24 met the criteria (21 circles and three ellipses). Eight use fixed spacing and 16 use the automatic spacing fallback. All 44 raster presets remain available. During v0.16.0 verification, raster-only exports of 6, 44 and 190 presets matched the v0.15.0 files byte for byte.

### Dynamics verification

| Selection | Size pressure | Opacity pressure | Size jitter | Angle jitter |
| --- | ---: | ---: | ---: | ---: |
| 68 Krita presets | 9 | 6 | 2 | 5 |
| 217 return conversions | 34 | 22 | 28 | 183 |

A preset can have more than one control. 20 of 68 and 211 of 217 presets received at least one control. Combined size controls were omitted in 155 return conversions. Exporting the respective remaining 48 and 6 presets separately produced byte-identical files to v0.16.0.

FX and ag-psd checked controls and percentages with differences below 0.00001 percentage points. The 14 synthetic Krita cases and 15 controls from [motion.abr](../tests/motion.abr) also cover disabled, combined and malformed settings. The 15 controls go through ABR → Krita bundle → ABR.

A separate comparison of the 27 computed presets with the [six original ABR files](abr-format-check.md) confirmed names, order, diameter, roundness, hardness, angle and spacing. The largest numerical difference was below 0.00001. In the Krita bundle, 20 of these presets used a masking brush and 18 used a texture. Both features are omitted. The 217 entries establish coverage of basic presets.

The [seven control shapes](krita-export.en.md) went through ABR → Krita bundle → ABR. At 50% stored roundness, earlier Krita dabs at 64 px had an axis ratio of about 0.494. The rotated ellipses measured ±30.03° for ±30° in the file. The measurements describe Krita. Painting behavior in Photoshop remains unverified.

With `-Stress`, the test writes the same 2,500 px shape 20,000 times and reads the file back. The file took 5,500,064 bytes without image masks. This tests the output limit. Memory consumption when opening 20,000 distinct KPP files was not measured.

After [building](../README.md#build-from-source), run [Test-AbrExport.ps1](../tests/Test-AbrExport.ps1) without extra dependencies. It also checks the dialog in both languages and themes, changed sources, cancellation, locked targets, repeat exports and the file size limit using an offset stream. [make-krita-fixtures.py](../tests/make-krita-fixtures.py) generates the fixtures.

For optional independent verification with Node.js, run these commands from the project directory.

~~~powershell
npm.cmd install --prefix .\dist\independent --ignore-scripts --no-save ag-psd@34.4.2
powershell.exe -STA -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-AbrExport.ps1 -Independent
~~~

`-SampleFolder` adds a folder containing the ten reference files. `-Collection` adds the separate 217-preset bundle. The app requires neither Node.js nor ag-psd.

**Pending in Photoshop.** Import from the Brushes menu, restart Photoshop, select each preset and paint a stroke. Compare names, links, individual dabs, spacing, diameter and rotation direction against documented Krita samples. Test light, medium and full pressure with a pen. Compare multiple dabs for size and angle jitter at matching size and spacing. Stroke fidelity remains unverified.
