function shouldBe(actual, expected) {
    if (actual !== expected)
        throw new Error(`Expected ${expected}, got ${actual}`);
}

// 1. BigInt literals across radices 2, 8, 10, 16 and Barrett modular reduction edge widths
shouldBe(0b11111111111111111111111111111111111111111111111111111111111111111n, (1n << 65n) - 1n);
shouldBe(-0o77777777777777777777777n, -((1n << 69n) - 1n));
shouldBe(0x123456789abcdef0123456789abcdef0123456789abcdef0n % 0x100000000000000010000000000000001n,
    0x123456789abcdef0123456789abcdef0123456789abcdef0n - (0x123456789abcdef0n * 0x100000000000000010000000000000001n));
{
    const mod = (1n << 255n) - 19n;
    const x = (1n << 509n) + 123456789012345678901234567890n;
    for (let i = 0; i < 64; ++i)
        shouldBe((x + BigInt(i)) % mod, ((x % mod) + BigInt(i)) % mod);
}

// 2. Class field initializer reparsing with private names and accessors
class FieldHolder {
    #priv = 40;
    #method() { return this.#priv; }
    get #getter() { return 2; }
    computed = this.#method() + this.#getter;
    static #staticPriv = 7;
    static readStatic() { return FieldHolder.#staticPriv; }
}
shouldBe(new FieldHolder().computed, 42);
shouldBe(FieldHolder.readStatic(), 7);

// 3. Regular expression syntax error messages
for (const bad of ["/[/", "/(?<1a>x)/", "/\\p{Invalid}/u", "/a{2,1}/"]) {
    let threw = false;
    try {
        eval(bad);
    } catch (e) {
        threw = e instanceof SyntaxError && e.message.length > 0;
    }
    shouldBe(threw, true);
}

// 4. Switch jump tables (simple int, negative min, empty, string)
function testSwitch(x) {
    switch (x) {
    case -2: return "neg2";
    case -1: return "neg1";
    case 0: return "zero";
    case 1: return "one";
    default: return "other";
    }
}
shouldBe(testSwitch(-2), "neg2");
shouldBe(testSwitch(0), "zero");
shouldBe(testSwitch(99), "other");

function testStringSwitch(s) {
    switch (s) {
    case "alpha": return 1;
    case "beta": return 2;
    case "gamma": return 3;
    default: return 0;
    }
}
shouldBe(testStringSwitch("beta"), 2);
shouldBe(testStringSwitch("delta"), 0);

// 5. Constant array buffers (all-dense atom strings, doubles incl. NaN/-0, Int32) & pureToBoolean
function testConstantArrays() {
    const s = ["one", "two", "three", "four"];
    const d = [0.0, -0.0, 1.5, 1e308, -1e-308];
    const i = [1, 2, 3, -2147483648, 2147483647];
    shouldBe(s.join(","), "one,two,three,four");
    shouldBe(Object.is(d[1], -0.0), true);
    shouldBe(i[3], -2147483648);
    shouldBe(Boolean(0 / 0), false);
    shouldBe(Boolean(NaN), false);
    shouldBe(Boolean(1.5), true);
}
testConstantArrays();

// 6. Generators and async functions exercising bytecodeGeneratorRemapOffsets
function* gen(n) {
    let sum = 0;
    for (let i = 0; i < n; ++i) {
        if (i === 2)
            yield sum;
        sum += i;
    }
    return sum;
}
{
    const g = gen(5);
    shouldBe(g.next().value, 1);
    shouldBe(g.next().value, 10);
}
