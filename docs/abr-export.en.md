# Krita → Photoshop · ABR 6.2

**English** · [Deutsch](abr-export.de.md) · [User guide](../README.md)

**Experimental from v0.15.0.** FX and an independent reader opened the generated files. Import, restart and painting tests in Photoshop and direct comparison with original brush impressions are pending.

## What transfers

Each preset gets a separate entry in `desc`. Its main tip references an uncompressed 8-bit mask in `samp` by ID. Identical masks with matching dimensions share a single image block. Presets keep their order, Unicode names and individual settings. FX shows a file name as a fallback for a missing name. Names longer than 4,095 UTF-16 code units are blocked.

| Source | Output |
| --- | --- |
| Single-channel 8-bit GBR | Unchanged opacity values |
| Opaque 8-bit PNG with equal RGB channels | Opacity = 255 − gray value. White becomes transparent. |
| Fixed spacing from 0.01 to 10 | Factor × 100 as a percentage. Automatic or unclear spacing gets a visible 25% fallback. |
| Size | Longest edge × scale, approximate. Missing scale or a result outside 1 to 2,500 px uses the original edge length. |
| Angle | Radians converted to degrees between −180° and 180°. Rotation direction is unverified. Missing values use 0°. |
| Engine, pressure, scatter, masking brushes and textures | Omitted. A smudge brush, for instance, only provides its simplified main tip. |

Computed shapes, GIH sequences, SVG, color, PNG transparency, empty masks and unresolved or ambiguous main tips are blocked. FX never substitutes a KPP thumbnail or a pattern for a tip. It uses only embedded data or resources resolved inside the bundle.

This exporter limits each edge to 2,500 px and each ABR to 20,000 presets and 512 MiB. Mask pixels are never resized. Each distinct mask takes width × height bytes plus headers and preset data. FX checks sources using SHA-256, then writes one mask at a time to a temporary file in the destination folder. A confirmed replacement happens only after a successful write. The pack editor retains its ABR v2 export.

## Windows verification

| Selection | Presets in ABR | Distinct masks |
| --- | ---: | ---: |
| Synthetic KPP and bundle | 6 of 11 | 4 |
| [Ten Krita reference files](krita-format-check.md) | 44 of 261 | 35 |
| [Collection previously converted from Photoshop to Krita](krita-export.en.md) | 190 of 217 | 88 |

FX and [ag-psd](https://github.com/Agamnentzar/ag-psd/blob/master/src/abr.ts) 34.4.2 read all three outputs. Names, order, dimensions and SHA-256 hashes of opacity values matched the selected sources. ag-psd confirmed the planned spacing, angle and size values. The synthetic case includes three presets sharing one mask at 1%, 50% and 60% spacing. The return trip checks the Krita data in the bundle. Settings lost during the initial conversion remain lost.

After [building](../README.md#build-from-source), run [Test-AbrExport.ps1](../tests/Test-AbrExport.ps1) without extra dependencies. It also checks the dialog in both languages and themes, changed sources, cancellation, locked targets, repeat exports and the file size limit using an offset stream. [make-krita-fixtures.py](../tests/make-krita-fixtures.py) generates the fixtures.

For optional independent verification with Node.js, run these commands from the project directory.

~~~powershell
npm.cmd install --prefix .\dist\independent --ignore-scripts --no-save ag-psd@34.4.2
powershell.exe -STA -NoProfile -ExecutionPolicy Bypass -File .\tests\Test-AbrExport.ps1 -Independent
~~~

`-SampleFolder` adds a folder containing the ten reference files. `-Collection` adds the separate 217-preset bundle. The app requires neither Node.js nor ag-psd.

**Pending in Photoshop.** Import from the Brushes menu, restart Photoshop, select each preset and paint a stroke. Compare names, links, individual dabs, spacing, diameter and rotation direction against documented Krita samples. Stroke fidelity remains unverified.
