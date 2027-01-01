// Optional independent check. Install ag-psd in dist/independent, outside the app.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const { createHash } = require('node:crypto');
const { readAbr } = require('../dist/independent/node_modules/ag-psd');
const [file, reference] = process.argv.slice(2);
const data = fs.readFileSync(file);
assert.equal(data.readUInt32BE(), 0x00060002);
// Also check the channel lengths skipped by the two pixel readers.
assert.equal(data.toString('ascii', 4, 12), '8BIMsamp');
const end = 16 + data.readUInt32BE(12);
let pos = 16;
while (pos < end) {
    const size = data.readUInt32BE(pos);
    const start = pos + 5 + data[pos + 4];
    const pixels = data.readUInt32BE(start + 272) * data.readUInt32BE(start + 276);
    assert.equal(data.readUInt32BE(start + 4), 3);
    assert.equal(data.readUInt32BE(start + 8), pixels + 279);
    assert.equal(data.readUInt32BE(start + 256), pixels + 23);
    assert.deepEqual(data.subarray(start + 12, start + 28), data.subarray(start + 264, start + 280));
    assert.equal(start + 283 + pixels + 8, pos + 4 + size);
    pos += 4 + Math.ceil(size / 4) * 4;
}
assert.equal(pos, end);
assert.equal(data.toString('ascii', end, end + 8), '8BIMdesc');
assert.equal(end + 12 + Math.ceil(data.readUInt32BE(end + 8) / 4) * 4, data.length);
const { brushes, samples } = readAbr(data, { throwForMissingFeatures: true });
const expected = JSON.parse(fs.readFileSync(reference, 'utf8'));
assert.equal(brushes.length, expected.length);
const byId = new Map(samples.map(s => [s.id, s]));
assert.equal(byId.size, samples.length);
assert.equal(new Set(brushes.filter(b => b.shape.type === 'sampled').map(b => b.shape.sampledData)).size, samples.length);
for (const [i, brush] of brushes.entries()) {
    const row = expected[i];
    const shape = brush.shape;
    assert.equal(brush.name, row.name);
    assert.equal(shape.type, row.computed ? 'computed' : 'sampled');
    assert.equal(shape.spacingOn, true);
    assert.ok(Math.abs(shape.spacing * 100 - row.spacing) < 0.01);
    assert.ok(Math.abs(brush.spacing - shape.spacing) < 1e-8);
    assert.ok(Math.abs(shape.angle - row.angle) < 0.1);
    assert.ok(Math.abs(shape.size - row.size) < 0.001);
    const d = row.dynamics;
    const percent = (actual, expected) => assert.ok(Math.abs(actual * 100 - expected) < 1e-5,
        `preset ${i}: expected ${expected}%, got ${actual * 100}%`);
    assert.equal(!!brush.shapeDynamics, d.size != null || d.random != null || d.angle != null);
    assert.equal(!!brush.transfer, d.opacity != null);
    assert.equal(brush.scatter, undefined);
    if (brush.shapeDynamics) {
        const s = brush.shapeDynamics;
        assert.equal(s.sizeDynamics.control, d.size == null ? 'off' : 'pen pressure');
        percent(s.minimumDiameter, d.size ?? 0);
        percent(s.sizeDynamics.jitter, d.random ?? 0);
        assert.equal(s.angleDynamics.control, 'off');
        percent(s.angleDynamics.jitter, d.angle ?? 0);
    }
    if (brush.transfer) {
        const t = brush.transfer;
        assert.equal(t.opacityDynamics.control, 'pen pressure');
        percent(t.opacityDynamics.minimum, d.opacity);
        percent(t.opacityDynamics.jitter, 0);
        assert.equal(t.flowDynamics.control, 'off');
        percent(t.flowDynamics.jitter, 0);
    }
    if (row.computed) {
        assert.equal(shape.sampledData, undefined);
        assert.equal(shape.flipX, false);
        assert.equal(shape.flipY, false);
        assert.ok(Math.abs(shape.roundness * 100 - row.roundness) < 0.01);
        assert.ok(Math.abs(shape.hardness * 100 - row.hardness) < 0.01);
        continue;
    }
    const sample = byId.get(shape.sampledData);
    assert.deepEqual(sample.bounds, { x: 0, y: 0, w: row.width, h: row.height });
    assert.equal(createHash('sha256').update(sample.alpha).digest('hex'), row.digest);
}
console.log('OK ag-psd', brushes.length, 'presets,', samples.length, 'samples');
