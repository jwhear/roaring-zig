const std = @import("std");
const expect = std.testing.expect;
const print = std.debug.print;
const heap = std.heap;

const roaring = @import("roaring.zig");
const Bitmap = roaring.Bitmap;

test "create + free" {
    var b = try Bitmap.create();
    b.free();
}

test "createWithCapacity + free" {
    var b = try Bitmap.createWithCapacity(100);
    b.free();
}

test "of + free" {
    // From tuple
    var b = try Bitmap.of(.{ 100, 200 });
    b.free();

    // From array
    const arr = [_]u32{ 100, 200 };
    var c = try Bitmap.of(arr);
    c.free();
}

test "add, remove" {
    var b = try Bitmap.create();
    b.add(6);
    b.add(7);
    try expect(b.contains(6));
    try expect(b.contains(7));
    b.remove(6);
    try expect(!b.contains(6));
    b.free();
}

test "and, or" {
    var a = try Bitmap.create();
    defer a.free();
    a.add(7);

    var b = try Bitmap.create();
    defer b.free();
    b.add(2);
    b.add(7);

    var andResult = try a._and(b);
    defer andResult.free();
    try expect(andResult.contains(7));
    try expect(andResult.cardinality() == 1);

    var orResult = try a._or(b);
    defer orResult.free();
    try expect(orResult.contains(2));
    try expect(orResult.contains(7));
    try expect(orResult.cardinality() == 2);
}

test "or many" {
    var bitmaps: [3]*const Bitmap = undefined;
    bitmaps[0] = try Bitmap.fromRange(1, 20, 1);
    bitmaps[1] = try Bitmap.fromRange(101, 120, 1);
    bitmaps[2] = try Bitmap.fromRange(1001, 1020, 1);

    const ret = try Bitmap._orMany(bitmaps[0..]);
    try expect(ret.contains(2));
    try expect(ret.contains(102));
    try expect(ret.contains(1002));
}

test "iterator" {
    var a = try Bitmap.create();
    defer a.free();
    a.add(7);
    a.add(17);
    a.add(27);
    a.add(37);

    var it = a.iterator();
    //while (it.next()) |val| {
    //print("iterator: {}\n", .{ val });
    //}
    try expect(it.next().? == 7);
    try expect(it.next().? == 17);
    try expect(it.next().? == 27);
    try expect(it.next().? == 37);
    try expect(it.next() == null);
    try expect(!it.hasValue());

    //// Let's try starting somewhere else and working backwards
    it = a.iterator();
    _ = it.moveEqualOrLarger(16);
    try expect(it.hasValue());
    try expect(it.previous().? == 17);
    try expect(it.previous().? == 7);
    try expect(it.previous() == null);
    try expect(!it.hasValue());
}

test "frozen" {
    var a = try Bitmap.create();
    defer a.free();
    a.add(7);
    a.add(17);
    a.add(27);
    a.add(37);

    const len = a.frozenSizeInBytes();
    var buf = try roaring.allocForFrozen(heap.page_allocator, len);
    a.frozenSerialize(buf);
    const b = try Bitmap.frozenView(buf[0..]);
    try expect(a.eql(b));
}

test "portable serialize/deserialize" {
    var a = try Bitmap.fromRange(0, 10, 1);
    defer a.free();

    var buf: [1024]u8 = undefined;
    const neededBytes = a.portableSizeInBytes();
    try expect(neededBytes < buf.len);
    try expect(neededBytes == a.portableSerialize(buf[0..]));
    const b = try Bitmap.portableDeserializeSafe(buf[0..]);
    defer b.free();
    try expect(a.eql(b));
}

test "lazy bitwise" {
    var a = try Bitmap.fromRange(0, 10, 1);
    defer a.free();
    var b = try Bitmap.fromRange(5, 15, 1);
    defer b.free();

    var c = try a._orLazy(b, false);
    c.repairAfterLazy();
    try expect(c.eql(try Bitmap.fromRange(0, 15, 1)));

    c._xorLazyInPlace(b);
    c.repairAfterLazy();
    try expect(c.eql(try Bitmap.fromRange(0, 5, 1)));
}

test "select, rank" {
    var a = try Bitmap.fromRange(1, 10, 1);
    defer a.free();

    var third: u32 = 0;
    try expect(a.select(2, &third)); // rank counting starts at 0
    try expect(third == 3);

    try expect(a.rank(3) == 3);
}

test "_andnot" {
    var a = try Bitmap.fromRange(0, 10, 1);
    defer a.free();
    var b = try Bitmap.fromRange(5, 15, 1);
    defer b.free();

    var res = try a._andnot(b);
    try expect(res.eql(try Bitmap.fromRange(0, 5, 1)));
}

test "min & max" {
    var a = try Bitmap.fromRange(0, 10, 1);
    defer a.free();
    try expect(0 == a.minimum());
    try expect(9 == a.maximum());
}

test "catch 'em all" {
    var a = try Bitmap.create();
    defer a.free();
    var b = try Bitmap.createWithCapacity(100);
    defer b.free();

    var c = try Bitmap.fromRange(10, 20, 2);
    defer c.free();

    var vals = [_]u32{ 6, 2, 4 };
    var d = try Bitmap.fromSlice(vals[0..]);
    defer d.free();

    try expect(d.getCopyOnWrite() == false);
    d.setCopyOnWrite(true);
    try expect(d.getCopyOnWrite() == true);

    var e = try d.copy();
    defer e.free();

    _ = e.overwrite(c);

    a.add(17);

    b.addMany(vals[0..]);

    try expect(b.addChecked(13));
    try expect(!b.addChecked(13));

    b.addRangeClosed(20, 30);
    b.addRange(100, 200);

    b.remove(100);
    try expect(!b.removeChecked(200));
    try expect(b.removeChecked(199));

    b.removeMany(vals[0..]);

    b.removeRange(110, 120);
    b.removeRangeClosed(0, 1000);

    b.clear();
    try expect(!b.contains(100));
    try expect(c.contains(12));

    try expect(!c.containsRange(10, 20));

    try expect(b.empty());

    (try a._and(b)).free();
    a._andInPlace(b);
    _ = a._andCardinality(b);

    _ = a.intersect(b);
    _ = a.jaccardIndex(b);

    (try a._or(b)).free();
    a._orInPlace(b);
    var other_bitmaps = [_]*const Bitmap{ b, c, d };
    (try Bitmap._orMany(&other_bitmaps)).free();
    (try Bitmap._orManyHeap(&other_bitmaps)).free();
    _ = a._orCardinality(b);

    (try a._xor(b)).free();
    a._xorInPlace(b);
    _ = a._xorCardinality(b);
    (try Bitmap._xorMany(&other_bitmaps)).free();

    (try a._andnot(b)).free();
    a._andnotInPlace(b);
    _ = a._andnotCardinality(b);

    (try a.flip(0, 10)).free();
    a.flipInPlace(0, 10);

    (try a._orLazy(b, false)).free();
    a._orLazyInPlace(b, false);
    (try a._xorLazy(b)).free();
    a._xorLazyInPlace(b);
    a.repairAfterLazy();

    var buf: [1024]u8 align(32) = undefined;
    try expect(c.sizeInBytes() <= buf.len);
    var len = c.serialize(buf[0..]);
    var cPrime = try Bitmap.deserialize(buf[0..len]);
    cPrime.free();

    try expect(c.portableSizeInBytes() <= buf.len);
    len = c.portableSerialize(buf[0..]);
    cPrime = try Bitmap.portableDeserialize(buf[0..len]);
    cPrime.free();

    cPrime = try Bitmap.portableDeserializeSafe(buf[0..len]);
    cPrime.free();

    try expect(Bitmap.portableDeserializeSize(buf[0..]) < buf.len);

    len = c.frozenSizeInBytes();
    try expect(len < buf.len);
    c.frozenSerialize(buf[0..]);
    const view: *const Bitmap = try Bitmap.frozenView(buf[0..len]);
    try expect(c.eql(view));

    var f = try Bitmap.fromRange(10, 50, 1);
    defer f.free();
    var g = try Bitmap.fromRange(20, 40, 1);
    defer g.free();
    try expect(g.isSubset(f));
    try expect(g.isStrictSubset(f));

    _ = a.cardinality();
    _ = a.cardinalityRange(0, 100);
    _ = a.minimum();
    _ = a.maximum();

    var el: u32 = 0;
    _ = a.select(3, &el);
    _ = a.rank(3);

    a.printfDescribe();
    a.printf();

    _ = a.removeRunCompression();
    _ = a.runOptimize();
    _ = a.shrinkToFit();

    var it = c.iterator();
    while (it.hasValue()) {
        _ = it.currentValue();
        _ = it.next();
        _ = it.previous();
        _ = it.next();
    }
    _ = it.moveEqualOrLarger(10);
    _ = it.read(vals[0..]);
}

fn iterate_sum(value: u32, data: ?*anyopaque) callconv(.c) bool {
    const ptr: *u32 = @ptrCast(@alignCast(data));
    ptr.* += value;
    return true;
}

test "iterate" {
    var b = try Bitmap.of(.{ 1, 2, 3 });
    defer b.free();

    var sum: u32 = 0;
    _ = b.iterate(iterate_sum, &sum);
    try expect(sum == 6);
}

test "addOffset" {
    var b = try Bitmap.of(.{ 1, 2, 3 });
    defer b.free();

    var c = try b.addOffset(10);
    defer c.free();

    try expect(!c.contains(1));
    try expect(!c.contains(2));
    try expect(!c.contains(3));
    try expect(c.contains(11));
    try expect(c.contains(12));
    try expect(c.contains(13));
}

test "intersectWithRange" {
    var b = try Bitmap.of(.{ 1, 30, 100 });
    defer b.free();

    try expect(!b.intersectWithRange(0, 1));
    try expect(b.intersectWithRange(0, 2));
    try expect(b.intersectWithRange(1, 10));
    try expect(!b.intersectWithRange(2, 10));
    try expect(b.intersectWithRange(1, 100));
}

test "init variants" {
    var a: Bitmap = undefined;
    try a.initWithCapacity(10);
    a.add(450);
    try expect(a.contains(450));
    a.clear();

    a.initCleared();
    a.add(450);
    try expect(a.contains(450));
    a.clear();
}

test "statistics" {
    var a = try Bitmap.of(.{ 7, 12, 200 });
    const stats = a.statistics();
    //std.debug.print("{}\n", .{stats});
    _ = stats;
}

test "portableDeserializeFrozen" {
    var a = try Bitmap.fromRange(0, 10, 1);
    defer a.free();

    var buf: [1024]u8 = undefined;
    const neededBytes = a.portableSizeInBytes();
    try expect(neededBytes < buf.len);
    try expect(neededBytes == a.portableSerialize(buf[0..]));
    const b = try Bitmap.portableDeserializeFrozen(buf[0..]);
    defer b.free();
    try expect(a.eql(b));
}

const PortableOp = enum { or_, and_, andnot, xor };

// Checks a portable*InPlace method against deserializing `buf` and then
//  combining the two bitmaps.  `len` is the size of the bitmap in `buf`.
fn checkPortableInPlace(a: *const Bitmap, buf: []const u8, len: usize) !void {
    const b = try Bitmap.portableDeserializeSafe(buf);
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
fn checkPortableInPlaceFails(a: *Bitmap, buf: []const u8) !void {
    const before = try a.copy();
    defer before.free();
    const err = roaring.RoaringError.deserialize_failed;
    try std.testing.expectError(err, a.portableOrInPlace(buf));
    try std.testing.expectError(err, a.portableAndInPlace(buf));
    try std.testing.expectError(err, a.portableAndnotInPlace(buf));
    try std.testing.expectError(err, a.portableXorInPlace(buf));
    try expect(a.eql(before));
}

// Serializes `b` at an odd address, followed by some unrelated bytes.
// The caller frees the returned buffer; the bitmap starts at index 1.
fn serializeUnaligned(b: *const Bitmap) ![]align(16) u8 {
    const len = b.portableSizeInBytes();
    const buf = try std.testing.allocator.alignedAlloc(u8, .@"16", len + 8);
    @memset(buf, 0xFF);
    try expect(len == b.portableSerialize(buf[1..]));
    return buf;
}

test "portable in-place operations" {
    // One bitmap per kind of container (array, bitset, run), an empty one, one
    //  that has no key in common with the others, and one with all the kinds.
    const array = try Bitmap.fromRange(0, 60000, 100);
    defer array.free();
    const bitset = try Bitmap.fromRange(1, 60000, 3);
    defer bitset.free();
    const run = try Bitmap.fromRange(1000, 50000, 1);
    defer run.free();
    try expect(run.runOptimize());
    const empty = try Bitmap.create();
    defer empty.free();
    const disjoint = try Bitmap.fromRange(1 << 20, (1 << 20) + 60000, 7);
    defer disjoint.free();
    const mixed = try disjoint.copy();
    defer mixed.free();
    mixed._orInPlace(array);
    mixed.addRange(65536, 131072);
    mixed.addMany(@constCast(&[_]u32{ 131073, 200000, 4294967295 }));
    _ = mixed.runOptimize();

    const bitmaps = [_]*Bitmap{ array, bitset, run, empty, disjoint, mixed };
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
        var pair: [2]*Bitmap = undefined;
        for (&pair) |*b| {
            b.* = try Bitmap.create();
            for (0..random.uintLessThan(u32, 5)) |_| {
                const key = random.uintLessThan(u32, 4);
                const start = (key << 16) + random.uintLessThan(u32, 30000);
                switch (random.uintLessThan(u8, 3)) {
                    0 => for (0..random.uintLessThan(usize, 100)) |_| b.*.add(start + random.uintLessThan(u32, 30000)),
                    1 => for (0..10000) |_| b.*.add(start + random.uintLessThan(u32, 30000)),
                    else => b.*.addRange(start, start + random.uintLessThan(u32, 60000)),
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
    const a = try Bitmap.of(.{ 1, 2, 3, 100000 });
    defer a.free();
    try checkPortableInPlaceFails(a, &.{});
    try checkPortableInPlaceFails(a, "this is not a serialized bitmap");

    // All the truncated versions of a bitmap with three kinds of containers
    const b = try Bitmap.fromRange(0, 65536, 3);
    defer b.free();
    b.addRange(65536, 80000);
    b.addMany(@constCast(&[_]u32{ 200000, 200002, 200004 }));
    _ = b.runOptimize();
    const len = b.portableSizeInBytes();
    const buf = try serializeUnaligned(b);
    defer std.testing.allocator.free(buf);
    for (0..len) |n| try checkPortableInPlaceFails(a, buf[1..][0..n]);

    // The array container is at the end: make its values unsorted
    std.mem.writeInt(u16, buf[len - 1 ..][0..2], 0, .little);
    try checkPortableInPlaceFails(a, buf[1..][0..len]);
}

// Run this test last: it sets and then unsets the memory allocator
test "custom allocator" {
    roaring.setAllocator(std.testing.allocator);
    defer roaring.freeAllocator();

    var b = try Bitmap.create();
    b.add(6);
    b.add(7);
    try expect(b.contains(6));
    try expect(b.contains(7));
    b.remove(6);
    try expect(!b.contains(6));
    b.free();
}
