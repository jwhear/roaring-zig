const std = @import("std");
const expect = std.testing.expect;
const heap = std.heap;

const roaring = @import("roaring.zig");
const roaring64 = @import("roaring64.zig");
const Bitmap64 = roaring64.Bitmap64;

fn runCommonSuite() !void {
    // Basic create/add/remove/contains
    var a = try Bitmap64.create();
    defer a.free();
    a.add(6);
    a.add(7);
    try expect(a.contains(6));
    try expect(a.contains(7));
    a.remove(6);
    try expect(!a.contains(6));

    // Bitwise and/or/xor with ranges
    var r1 = try Bitmap64.fromRange(0, 10, 1);
    defer r1.free();
    var r2 = try Bitmap64.fromRange(5, 15, 1);
    defer r2.free();

    var andResult = try r1._and(r2);
    defer andResult.free();
    try expect(andResult.contains(5));

    var orResult = try r1._or(r2);
    defer orResult.free();
    try expect(orResult.contains(2));
    try expect(orResult.contains(12));

    var xorResult = try r1._xor(r2);
    defer xorResult.free();
    try expect(xorResult.contains(2));
    try expect(!xorResult.contains(7));

    // andnot
    var andnotResult = try r1._andnot(r2);
    defer andnotResult.free();
    try expect(andnotResult.contains(0));
    try expect(!andnotResult.contains(7));

    // Min/max/select/rank
    try expect(0 == r1.minimum());
    try expect(9 == r1.maximum());
    var third: u64 = 0;
    _ = r1.select(2, &third);
    try expect(third == 2);
    _ = r1.rank(3);

    // Intersect with range
    try expect(r1.intersectWithRange(0, 2));
    try expect(!r1.intersectWithRange(10, 12));

    // Portable serialization (safe)
    var buf: [4096]u8 = undefined;
    const neededBytes = r2.portableSizeInBytes();
    try expect(neededBytes <= buf.len);
    try expect(neededBytes == r2.portableSerialize(buf[0..]));
    var deser = try Bitmap64.portableDeserializeSafe(buf[0..]);
    defer deser.free();
    try expect(r2.eql(deser));
    try expect(Bitmap64.portableDeserializeSize(buf[0..]) == neededBytes);

    // Frozen view (requires shrink_to_fit first per CRoaring docs)
    _ = r2.shrinkToFit();
    const frozenLen = r2.frozenSizeInBytes();
    var frozenBuf = try roaring.allocForFrozen(heap.page_allocator, frozenLen);
    defer heap.page_allocator.free(frozenBuf);
    r2.frozenSerialize(frozenBuf[0..]);
    const view = try Bitmap64.frozenView(frozenBuf[0..]);
    try expect(r2.eql(view));

    // Iterator bulk read
    var it = try r1.iterator();
    defer it.free();
    var tmp: [128]u64 = undefined;
    var counter: u128 = 0;
    while (true) {
        const n = it.read(tmp[0..]);
        var i: usize = 0;
        while (i < n) : (i += 1) counter += tmp[i];
        if (n < tmp.len) break;
    }
    if (counter == 0) {
        // no-op
    }
}

test "Bitmap64 common suite" {
    try runCommonSuite();
}

const PortableOp = enum { or_, and_, andnot, xor };

// Checks a portable*InPlace method against deserializing `buf` and then
//  combining the two bitmaps.  `len` is the size of the bitmap in `buf`.
fn checkPortableInPlace(a: *const Bitmap64, buf: []const u8, len: usize) !void {
    const b = try Bitmap64.portableDeserializeSafe(buf);
    defer b.free();
    for (std.enums.values(PortableOp)) |op| {
        const expected = try a.copy();
        defer expected.free();
        const actual = try a.copy();
        defer actual.free();
        const bytes_read = switch (op) {
            .or_ => blk: {
                expected._orInPlace(b);
                break :blk try actual.portableOrInPlace(buf);
            },
            .and_ => blk: {
                expected._andInPlace(b);
                break :blk try actual.portableAndInPlace(buf);
            },
            .andnot => blk: {
                expected._andnotInPlace(b);
                break :blk try actual.portableAndnotInPlace(buf);
            },
            .xor => blk: {
                expected._xorInPlace(b);
                break :blk try actual.portableXorInPlace(buf);
            },
        };
        try expect(bytes_read == len);
        try expect(actual.eql(expected));
        try expect(actual.cardinality() == expected.cardinality());
    }
}

// Checks that the portable*InPlace methods reject `buf` and leave `a` unchanged.
fn checkPortableInPlaceFails(a: *Bitmap64, buf: []const u8) !void {
    const before = try a.copy();
    defer before.free();
    const err = roaring64.RoaringError.deserialize_failed;
    try std.testing.expectError(err, a.portableOrInPlace(buf));
    try std.testing.expectError(err, a.portableAndInPlace(buf));
    try std.testing.expectError(err, a.portableAndnotInPlace(buf));
    try std.testing.expectError(err, a.portableXorInPlace(buf));
    try expect(a.eql(before));
}

// Serializes `b` at an odd address, followed by some unrelated bytes.
// The caller frees the returned buffer; the bitmap starts at index 1.
fn serializeUnaligned(b: *const Bitmap64) ![]align(16) u8 {
    const len = b.portableSizeInBytes();
    const buf = try std.testing.allocator.alignedAlloc(u8, .@"16", len + 8);
    @memset(buf, 0xFF);
    try expect(len == b.portableSerialize(buf[1..]));
    return buf;
}

test "portable in-place operations" {
    // One bitmap per kind of container (array, bitset, run), an empty one, one
    //  that has no key in common with the others, and one with all the kinds.
    const array = try Bitmap64.fromRange(0, 60000, 100);
    defer array.free();
    const bitset = try Bitmap64.fromRange(1, 60000, 3);
    defer bitset.free();
    const run = try Bitmap64.fromRange(1000, 50000, 1);
    defer run.free();
    try expect(run.runOptimize());
    const empty = try Bitmap64.create();
    defer empty.free();
    const disjoint = try Bitmap64.fromRange(1 << 40, (1 << 40) + 60000, 7);
    defer disjoint.free();
    const mixed = try disjoint.copy();
    defer mixed.free();
    mixed._orInPlace(array);
    mixed.addRange(65536, 131072);
    mixed.addMany(@constCast(&[_]u64{ 131073, 200000, 4294967295 }));
    _ = mixed.runOptimize();

    const bitmaps = [_]*Bitmap64{ array, bitset, run, empty, disjoint, mixed };
    for (bitmaps) |b| {
        const buf = try serializeUnaligned(b);
        defer std.testing.allocator.free(buf);
        const len = b.portableSizeInBytes();
        for (bitmaps) |a| {
            try checkPortableInPlace(a, buf[1..], len); // with trailing bytes
            try checkPortableInPlace(a, buf[1..][0..len], len);
        }
    }
}

test "portable in-place operations: random bitmaps" {
    var prng = std.Random.DefaultPrng.init(12345);
    const random = prng.random();
    for (0..200) |_| {
        var pair: [2]*Bitmap64 = undefined;
        for (&pair) |*b| {
            b.* = try Bitmap64.create();
            for (0..random.uintLessThan(u32, 5)) |_| {
                const key = random.uintLessThan(u64, 4);
                const start = (key << 40) + (random.uintLessThan(u64, 2) << 16) + random.uintLessThan(u64, 30000);
                switch (random.uintLessThan(u8, 3)) {
                    0 => for (0..random.uintLessThan(usize, 100)) |_| b.*.add(start + random.uintLessThan(u64, 30000)),
                    1 => for (0..10000) |_| b.*.add(start + random.uintLessThan(u64, 30000)),
                    else => b.*.addRange(start, start + random.uintLessThan(u64, 60000)),
                }
            }
            if (random.boolean()) _ = b.*.runOptimize();
        }
        defer for (pair) |b| b.free();
        const buf = try serializeUnaligned(pair[1]);
        defer std.testing.allocator.free(buf);
        try checkPortableInPlace(pair[0], buf[1..], pair[1].portableSizeInBytes());
    }
}

test "portable in-place operations: invalid input" {
    const a = try Bitmap64.of(.{ 1, 2, 3, 100000 });
    defer a.free();
    try checkPortableInPlaceFails(a, &.{});
    try checkPortableInPlaceFails(a, "this is not a serialized bitmap");

    // All the truncated versions of a bitmap with three kinds of containers
    const b = try Bitmap64.fromRange(0, 65536, 3);
    defer b.free();
    b.addRange(65536, 80000);
    b.addMany(@constCast(&[_]u64{ 200000, 200002, 200004 }));
    _ = b.runOptimize();
    const len = b.portableSizeInBytes();
    const buf = try serializeUnaligned(b);
    defer std.testing.allocator.free(buf);
    for (0..len) |n| try checkPortableInPlaceFails(a, buf[1..][0..n]);

    // The array container is at the end: make its values unsorted
    std.mem.writeInt(u16, buf[len - 1 ..][0..2], 0, .little);
    try checkPortableInPlaceFails(a, buf[1..][0..len]);
}
