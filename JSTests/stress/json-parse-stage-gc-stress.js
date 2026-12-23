//@ runDefault("--gcMaxHeapSize=100000")

function assert(condition, message) {
    if (!condition)
        throw new Error(message || "assertion failed");
}

const items = [];
for (let i = 0; i < 64; ++i) {
    items.push({
        id: i,
        tag: "cached-tag-" + (i & 3),
        unique: "unique-payload-string-" + i + "-" + "x".repeat(32),
        ratio: i + 0.125,
        small: i * 3,
    });
}
const payload = JSON.stringify(items);

for (let round = 0; round < 30; ++round) {
    const parsed = JSON.parse(payload);
    assert(parsed.length === 64);
    for (let i = 0; i < 64; ++i) {
        assert(parsed[i].id === i);
        assert(parsed[i].tag === "cached-tag-" + (i & 3));
        assert(parsed[i].unique === "unique-payload-string-" + i + "-" + "x".repeat(32));
        assert(parsed[i].ratio === i + 0.125);
        assert(parsed[i].small === i * 3);
    }
}
