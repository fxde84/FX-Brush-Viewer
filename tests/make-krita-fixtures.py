"""Build the small synthetic Krita samples with Python 3 (standard library)."""
import base64
import hashlib
from pathlib import Path
import struct
import zipfile
import zlib


def chunk(kind, payload):
    return struct.pack(">I", len(payload)) + kind + payload + struct.pack(">I", zlib.crc32(kind + payload))


def png(pixels, annotation=b""):
    header = struct.pack(">2I5B", len(pixels) // 4, 1, 8, 6, 0, 0, 0)
    return (b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", header) + annotation
            + chunk(b"IDAT", zlib.compress(b"\0" + pixels)) + chunk(b"IEND", b""))


def preset(name, filename, kind=b"zTXt", extra="", embedded=b"", definition=None, engine="paintbrush"):
    brush = definition or f'<Brush type="png_brush" filename="{filename}"/>'
    if embedded:
        extra += (f'<resources><resource filename="{filename}" type="brushes" '
                  f'md5sum="{hashof(embedded)}"><![CDATA[{base64.b64encode(embedded).decode()}]]>'
                  '</resource></resources>')
    xml = (f'<Preset name="{name}" paintopid="{engine}">'
           f'<param name="brush_definition"><![CDATA[{brush}]]></param>{extra}</Preset>').encode()
    if kind == b"zTXt":
        xml = b"\0" + zlib.compress(xml)
    if kind == b"iTXt":
        xml = b"\1\0\0\0" + zlib.compress(xml)
    return png(b"\xff\0\0\xff", chunk(b"tEXt", b"version\x005.0") + chunk(kind, b"preset\0" + xml))


def hashof(data):
    return hashlib.md5(data).hexdigest()


def generate():
    tip = png(bytes([1, 40, 90, 127, 9, 8, 7, 0]))
    texture = png(bytes([4, 18, 55, 255] * 3))
    params = ('<param name="Texture/Pattern/Enabled">true</param>'
              '<param name="Texture/Pattern/PatternFileName">paper.png</param>')
    Path(__file__).with_name("single.kpp").write_bytes(preset("Solo", "ink.png", b"iTXt", embedded=tip))
    entries = {
        "paintoppresets/one.kpp": preset("First", "ink.png", extra=params),
        "paintoppresets/two.kpp": preset("Second", "ink.png", b"tEXt"),
        "paintoppresets/external.kpp": preset("External", "missing.png"),
        "paintoppresets/ambiguous.kpp": preset("Ambiguous", "same.png"),
        "paintoppresets/corrupt.kpp": preset("Broken", "ink.png")[:-9],
        "paintoppresets/invalid.kpp": preset("Invalid", "invalid.png"),
        "paintoppresets/path.kpp": preset("Explicit", "b/same.png"),
        "paintoppresets/unsafe.kpp": preset("Unsafe", "../ink.png"),
        "paintoppresets/preview.kpp": preset("Preview", "preview.png"),
        "brushes/preview.png": preset("Nested", "ink.png"),
        "brushes/same.png": tip,
        "brushes/ink.png": tip,
        "brushes/a/same.png": tip,
        "brushes/b/same.png": texture,
        "brushes/invalid.png": tip,
        "patterns/paper.png": texture,
    }
    manifest = ['<m:manifest xmlns:m="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0">']
    for path, data in entries.items():
        checksum = "0" * 32 if path == "brushes/invalid.png" else hashof(data)
        manifest.append(f'<m:file-entry m:full-path="{path}" m:md5sum="{checksum}"/>')
    manifest.append('<m:file-entry m:full-path="paintoppresets/gone.kpp"/></m:manifest>')
    entries["META-INF/manifest.xml"] = "".join(manifest).encode()
    entries["preview.png"] = texture
    entries["brushes/missing.png"] = tip  # deliberately not listed
    entries["brushes/../missing.png"] = tip
    with zipfile.ZipFile(Path(__file__).with_name("sample.bundle"), "w") as archive:
        for path, data in reversed(list(entries.items())):
            archive.writestr(zipfile.ZipInfo(path), data, zipfile.ZIP_DEFLATED)


def export_cases():
    # Same opacity bytes from PNG and GBR, plus a second geometry and an odd length.
    gray = png(bytes(v for g in (255, 254, 105, 0) for v in (g, g, g, 255)))

    def gbr(width, height, data):
        return struct.pack(">5I4sI", 30, 2, width, height, 1, b"GIMP", 98) + b"x\0" + data

    def brush(name, path, spacing=".01", angle="0", scale="1", auto="0", **kw):
        kind = "png" if path.endswith(".png") else "gbr"
        definition = (f'<Brush type="{kind}_brush" filename="{path}" BrushVersion="2" '
                      f'spacing="{spacing}" angle="{angle}" scale="{scale}" useAutoSpacing="{auto}"/>')
        return preset(name, path, b"iTXt", definition=definition, **kw)

    alpha = bytes((0, 1, 150, 255))
    Path(__file__).with_name("raster.kpp").write_bytes(
        brush("Öl &amp; 墨 🖌", "tip.gbr", embedded=gbr(4, 1, alpha)))
    extra = ''.join(f'<param name="{key}">true</param>' for key in
                    ["PressureSize", "PressureScatter", "MaskingBrush/Enabled", "Texture/Pattern/Enabled"])
    entries = {
        "paintoppresets/a.kpp": brush("Twin", "gray.png", ".5", "1.5707963267948966", "2", extra=extra),
        "paintoppresets/b.kpp": brush("Twin", "gray.png", ".6", "-0.7853981633974483"),
        "paintoppresets/c.kpp": brush("Square", "square.gbr", auto="1"),
        "paintoppresets/d.kpp": brush("Odd", "odd.gbr", "NaN", "Infinity", "-1"),
        "paintoppresets/e.kpp": brush("Blank", "blank.gbr"),
        "paintoppresets/f.kpp": brush("Limit", "wide.gbr"),
        "paintoppresets/g.kpp": brush("Oversize", "over.gbr"),
        "paintoppresets/h.kpp": brush("Alpha", "alpha.png"),
        "paintoppresets/i.kpp": preset("Generated", "", definition='<Brush type="auto_brush"/>'),
        "paintoppresets/j.kpp": brush("Pipe", "anim.gih"),
        "brushes/gray.png": gray,
        "brushes/alpha.png": png(bytes((0, 0, 0, 127))),
        "brushes/square.gbr": gbr(2, 2, alpha),
        "brushes/odd.gbr": gbr(3, 1, alpha[1:]),
        "brushes/blank.gbr": gbr(1, 1, b"\0"),
        "brushes/wide.gbr": gbr(2500, 1, b"\xff" * 2500),
        "brushes/over.gbr": gbr(2501, 1, b"\xff" * 2501),
        "brushes/anim.gih": b"animation\n2\n" + gbr(4, 1, alpha) * 2,
    }
    write_export_bundle("raster.bundle", entries)


def write_export_bundle(filename, entries):
    manifest = ['<m:manifest xmlns:m="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0">']
    for path, data in entries.items():
        manifest.append(f'<m:file-entry m:full-path="{path}" m:md5sum="{hashof(data)}"/>')
    entries["META-INF/manifest.xml"] = ("".join(manifest) + "</m:manifest>").encode()
    with zipfile.ZipFile(Path(__file__).with_name(filename), "w") as archive:
        for path, data in reversed(list(entries.items())):
            archive.writestr(zipfile.ZipInfo(path), data, zipfile.ZIP_DEFLATED)


def computed_cases():
    shape = ('<MaskGenerator type="circle" id="default" spikes="2" diameter="64" '
             'ratio="0.5" hfade="0.4" vfade="0.4" antialiasEdges="1"/>')
    brush = ('<Brush type="auto_brush" BrushVersion="2" angle="0.5235987755982988" '
             'density="1" randomness="0" spacing="0.15" useAutoSpacing="0">' + shape + '</Brush>')
    extra = '<param name="PressureSize">true</param><param name="Texture/Pattern/Enabled">true</param>'
    Path(__file__).with_name("ellipse.kpp").write_bytes(preset("Geometry", "", definition=brush, extra=extra))
    entries = {}
    cases = [
        ("Geometry", brush.replace('ratio="0.5"', 'ratio="1"').replace("0.4", "1").replace('useAutoSpacing="0"', 'useAutoSpacing="1"')),
        ("Soft", brush.replace("0.4", "0").replace("0.5235987755982988", "5.759586531581287")),
        ("Thin", brush.replace('ratio="0.5"', 'ratio="0.01"').replace('"64"', '"2500"').replace('angle="0.5235987755982988"', 'angle="0"')),
        ("Small", brush.replace('"64"', '"1"').replace(' useAutoSpacing="0"', '')),
        ("Rectangle", brush.replace("circle", "rect")),
        ("Curve", brush.replace("default", "soft")),
        ("Gaussian", brush.replace("default", "gauss")),
        ("Star", brush.replace('spikes="2"', 'spikes="9"')),
        ("Noise", brush.replace('density="1"', 'density="0.5"')),
        ("Random", brush.replace('randomness="0"', 'randomness="1"')),
        ("Unequal", brush.replace('vfade="0.4"', 'vfade="0.3"')),
        ("Infinite", brush.replace('"64"', '"Infinity"')),
        ("Not a number", brush.replace("0.5235987755982988", "NaN")),
        ("Oversize", brush.replace('"64"', '"2501"')),
        ("Invalid fade", brush.replace("0.4", "-1")),
        ("Missing", brush.replace(' ratio="0.5"', '')),
        ("Ambiguous", brush.replace(shape, shape * 2)),
        ("Wrong engine", brush),
        ("Wrong version", brush.replace('BrushVersion="2"', 'BrushVersion="1"')),
    ]
    for i, (name, definition) in enumerate(cases):
        engine = "colorsmudge" if name == "Wrong engine" else "paintbrush"
        entries[f"paintoppresets/shape-{i:02}.kpp"] = preset(name, "", definition=definition, engine=engine)
    write_export_bundle("forms.bundle", entries)


def dynamics_cases():
    shape = ('<Brush type="auto_brush" BrushVersion="2" angle="0" density="1" randomness="0" '
             'spacing="0.15" useAutoSpacing="0"><MaskGenerator type="circle" id="default" '
             'spikes="2" diameter="64" ratio="0.5" hfade="0.4" vfade="0.4"/></Brush>')
    raster = '<Brush type="png_brush" filename="gray.png" BrushVersion="2" scale="1" angle="0"/>'
    entries = {"brushes/gray.png": png(bytes([0, 0, 0, 255, 255, 255, 255, 255]))}

    def option(key, sensor, curve, enabled="true", **values):
        xml = f'<!DOCTYPE params> <params id="{sensor}"><curve>{curve}</curve></params>'
        fields = {"Pressure" + key: enabled, key + "UseCurve": "true", key + "Value": "1",
                  key + "Sensor": xml, **values}
        return "".join(f'<param name="{k}"><![CDATA[{v}]]></param>' for k, v in fields.items() if v is not None)

    pressure = option("Size", "pressure", "0,0.4;1,1;")
    opacity = option("Opacity", "pressure", "0,0.3;1,1;", enabled=None)
    angle = option("Rotation", "fuzzy", "0,0.325;1,0.675;")
    cases = [
        ("DabControl A", raster, pressure + opacity + angle),
        ("DabControl B", shape, option("Size", "fuzzy", "0,0.25;1,1;") + angle),
        ("Common", raster, option("Opacity", "pressure", "0,0;1,1;", enabled="false",
                                  OpacityUseSameCurve="true", OpacitycommonCurve="0,0.625;1,1;")),
        ("Separate", raster, option("Size", "pressure", "0,0;1,1;", SizeUseSameCurve="false",
                                    SizecommonCurve="0,0.625;1,1;")),
        ("Disabled", raster, option("Size", "pressure", "0,0;1,1;", enabled="false") +
         option("Opacity", "pressure", "0,0;1,1;", OpacityUseCurve="false")),
        ("Combined", raster, option("Size", "sensorslist", "", SizeSensor=(
            '<params id="sensorslist"><ChildSensor id="pressure"/><ChildSensor id="fuzzy"/></params>'))),
        ("Nonlinear", raster, option("Opacity", "pressure", "0,0;0.4,0.1;1,1;")),
        ("Offset", raster, option("Rotation", "fuzzy", "0,0.2;1,0.9;")),
        ("Malformed", raster, option("Size", "pressure", "", SizeSensor="<params") + opacity),
        ("Range", raster, option("Size", "pressure", "0,-1;1,1;") +
         option("Rotation", "fuzzy", "0,NaN;1,1;")),
        ("Other", raster, option("Size", "speed", "0,0;1,1;") + option("Rotation", "pressure", "0,0;1,1;")),
        ("Scaled", raster, option("Opacity", "pressure", "0,0;1,1;", OpacityValue="0.5")),
        ("Smudge", raster, pressure + opacity + angle),
        ("No curve", raster, option("Size", "pressure", "", SizeSensor='<params id="pressure"/>')),
    ]
    for i, (name, definition, extra) in enumerate(cases):
        engine = "colorsmudge" if name == "Smudge" else "paintbrush"
        entries[f"paintoppresets/control-{i:02}.kpp"] = preset(name, "", definition=definition,
                                                              extra=extra, engine=engine)
    write_export_bundle("dynamics.bundle", entries)


if __name__ == "__main__":
    generate()
    export_cases()
    computed_cases()
    dynamics_cases()
