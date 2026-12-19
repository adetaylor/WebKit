function assert(condition, message) {
    if (!condition)
        throw new Error(message || "assertion failed");
}

function make16Bit(str) {
    return (str + "\u1234").slice(0, str.length);
}

const payload = JSON.stringify([
    {
        empty: "",
        uncached: "unique-string-0",
        negZero: -0,
        smallInt: 42,
        bigDecimal16: 1234567890123456.5,
        bigDecimal19: 1.234567890123456789,
        tinyLeadingZeros: 0.00000000000000000001,
        emptyArr: [],
        emptyObj: {},
        nested: { a: 1, b: "two" },
    },
    {
        empty: "",
        uncached: "unique-string-1",
        negZero: -0,
        smallInt: 99,
        bigDecimal16: 9876543210987654.25,
        bigDecimal19: 9.876543210987654321,
        tinyLeadingZeros: 0.00000000000000000001,
        emptyArr: [],
        emptyObj: {},
        nested: { a: 2, b: "three" },
    },
    {},
    { uncachedKey: "val" },
]);

const withWhitespace = '[{"a":1},{ },{"a":2},{"b":3},{"nested":{ },"empty":"","neg":-0}]';

for (const input of [payload, make16Bit(payload)]) {
    for (let i = 0; i < 4; ++i) {
        const parsed = JSON.parse(input);
        assert(parsed.length === 4);
        assert(parsed[0].empty === "");
        assert(parsed[0].uncached === "unique-string-0");
        assert(parsed[0].smallInt === 42);
        assert(parsed[0].bigDecimal16 === 1234567890123456.5);
        assert(parsed[0].tinyLeadingZeros === 1e-20);
        assert(Array.isArray(parsed[0].emptyArr) && parsed[0].emptyArr.length === 0);
        assert(Object.keys(parsed[0].emptyObj).length === 0);
        assert(parsed[0].nested.a === 1 && parsed[0].nested.b === "two");
        assert(parsed[1].uncached === "unique-string-1");
        assert(Object.keys(parsed[2]).length === 0);
        assert(parsed[3].uncachedKey === "val");
    }
}

for (const input of [withWhitespace, make16Bit(withWhitespace)]) {
    for (let i = 0; i < 4; ++i) {
        const parsed = JSON.parse(input);
        assert(parsed.length === 5);
        assert(parsed[0].a === 1);
        assert(Object.keys(parsed[1]).length === 0);
        assert(parsed[2].a === 2);
        assert(parsed[3].b === 3);
        assert(Object.keys(parsed[4].nested).length === 0);
        assert(parsed[4].empty === "");
        assert(Object.is(parsed[4].neg, -0));
    }
}
