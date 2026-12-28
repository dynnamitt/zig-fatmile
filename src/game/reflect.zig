//! Tells flecs how a component is laid out, so the Explorer can show and edit
//! its values (`explorer.zig`). Flecs knows nothing of Zig's structs: `describe`
//! walks one at compile time and gives flecs each field's name, type and offset.
//!
//! It takes `f32`, `bool`, integers of 8 to 64 bits, enums, structs, and arrays
//! of those; anything else doesn't compile. Types with no size (an enum with
//! one value) are left out, as there is nothing to show.
//!
//! A struct can say which values its fields may take, as a declaration
//! `ranges`: one `[2]f32` (least, most) per field it limits, by name. The
//! Explorer shows them; whoever reads the field must keep to them itself.
const std = @import("std");
const ecs = @import("zflecs");

// zflecs' `member_t` can't say "no name", which ends flecs' list of members,
// and it has no `ecs_enum_init`, so both are declared here (flecs.h).
const max_members = 32; // ECS_MEMBER_DESC_CACHE_SIZE
const Range = extern struct { min: f64 = 0, max: f64 = 0 };
const Member = extern struct {
    name: ?[*:0]const u8 = null,
    type: ecs.entity_t = 0,
    count: i32 = 0,
    offset: i32 = 0,
    unit: ecs.entity_t = 0,
    use_offset: bool = false,
    range: Range = .{},
    error_range: Range = .{},
    warning_range: Range = .{},
    size: ecs.size_t = 0,
    member: ecs.entity_t = 0,
};
const StructDesc = extern struct {
    entity: ecs.entity_t,
    members: [max_members]Member = @splat(.{}),
    create_member_entities: bool = false,
};
const Constant = extern struct {
    name: ?[*:0]const u8 = null,
    value: i64 = 0,
    value_unsigned: u64 = 0,
    constant: ecs.entity_t = 0,
};
const EnumDesc = extern struct {
    entity: ecs.entity_t,
    constants: [max_members]Constant = @splat(.{}),
    underlying_type: ecs.entity_t,
};
extern fn ecs_struct_init(world: *ecs.world_t, desc: *const StructDesc) ecs.entity_t;
extern fn ecs_enum_init(world: *ecs.world_t, desc: *const EnumDesc) ecs.entity_t;

/// Describes the registered component `T`, a struct, to flecs. Do it before
/// any entity has one.
pub fn describe(world: *ecs.world_t, comptime T: type) void {
    describeStruct(world, ecs.id(T), T);
}

fn describeStruct(world: *ecs.world_t, entity: ecs.entity_t, comptime T: type) void {
    const info = @typeInfo(T).@"struct";
    var desc: StructDesc = .{ .entity = entity };
    comptime var n = 0;
    inline for (info.field_names, info.field_types) |name, F| {
        if (@sizeOf(F) == 0) continue;
        if (n == max_members) @compileError(@typeName(T) ++ " has more fields than flecs takes at once");
        const Item, const count = switch (@typeInfo(F)) {
            .array => |a| .{ a.child, a.len },
            else => .{ F, 0 },
        };
        desc.members[n] = .{
            .name = name,
            .type = typeOf(world, entity, name, Item),
            .count = count,
            .offset = @offsetOf(T, name),
            .use_offset = true,
        };
        if (@hasDecl(T, "ranges") and @hasField(@TypeOf(T.ranges), name)) {
            const range: [2]f32 = @field(T.ranges, name);
            desc.members[n].range = .{ .min = range[0], .max = range[1] };
        }
        n += 1;
    }
    std.debug.assert(ecs_struct_init(world, &desc) != 0);
}

/// Flecs' type for `T`, the type of the field `name` of `owner`. Structs and
/// enums get a type of their own per field, named after it under `owner`: by
/// `@typeName` some would clash, as `rock.Form` and `shroom.Form` are both
/// `Form`.
fn typeOf(world: *ecs.world_t, owner: ecs.entity_t, name: [:0]const u8, comptime T: type) ecs.entity_t {
    switch (@typeInfo(T)) {
        .float, .int, .bool => return primitive(T),
        .@"struct" => {
            const entity = newType(world, owner, name, T);
            describeStruct(world, entity, T);
            return entity;
        },
        .@"enum" => |info| {
            const entity = newType(world, owner, name, T);
            // Zig gives an enum's tag as few bits as it needs; in memory it fills whole bytes.
            var desc: EnumDesc = .{ .entity = entity, .underlying_type = primitive(@Int(.unsigned, 8 * @sizeOf(T))) };
            if (info.field_names.len > max_members) @compileError(@typeName(T) ++ " has more values than flecs takes at once");
            inline for (info.field_names, info.field_values, 0..) |value_name, value, i|
                desc.constants[i] = .{ .name = value_name, .value_unsigned = value };
            std.debug.assert(ecs_enum_init(world, &desc) != 0);
            return entity;
        },
        else => @compileError("flecs can't be told of a " ++ @typeName(T)),
    }
}

fn newType(world: *ecs.world_t, owner: ecs.entity_t, name: [:0]const u8, comptime T: type) ecs.entity_t {
    return ecs.component_init(world, &.{
        .entity = ecs.entity_init(world, &.{ .use_low_id = true, .parent = owner, .name = name }),
        .type = .{ .alignment = @alignOf(T), .size = @sizeOf(T) },
    });
}

fn primitive(comptime T: type) ecs.entity_t {
    return switch (T) {
        bool => ecs.FLECS_IDecs_bool_tID_,
        u8 => ecs.FLECS_IDecs_u8_tID_,
        u16 => ecs.FLECS_IDecs_u16_tID_,
        u32 => ecs.FLECS_IDecs_u32_tID_,
        u64 => ecs.FLECS_IDecs_u64_tID_,
        i8 => ecs.FLECS_IDecs_i8_tID_,
        i16 => ecs.FLECS_IDecs_i16_tID_,
        i32 => ecs.FLECS_IDecs_i32_tID_,
        i64 => ecs.FLECS_IDecs_i64_tID_,
        f32 => ecs.FLECS_IDecs_f32_tID_,
        f64 => ecs.FLECS_IDecs_f64_tID_,
        else => @compileError("flecs has no " ++ @typeName(T)),
    };
}

const testing = std.testing;

extern fn ecs_ptr_to_json(world: *const ecs.world_t, @"type": ecs.entity_t, data: *const anyopaque) ?[*:0]u8;
extern fn ecs_ptr_from_json(world: *const ecs.world_t, @"type": ecs.entity_t, data: *anyopaque, json: [*:0]const u8, desc: ?*const anyopaque) ?[*:0]const u8;

const Inner = struct { on: bool, at: [2]f32 };
const One = enum { only };
const Outer = struct {
    small: u8,
    inner: Inner,
    big: i64,
    kind: enum { a, b, c },
    one: One = .only,
    rows: [2]Inner,
    count: u32,
};

test "flecs reads and writes a described component as Zig does" {
    const world = ecs.init();
    defer _ = ecs.fini(world);
    ecs.COMPONENT(world, Outer);
    describe(world, Outer);
    // Zig may lay the fields out in any order, so a wrong offset shows.
    var x: Outer = .{ .small = 7, .inner = .{ .on = true, .at = .{ 1.5, -2 } }, .big = -9, .kind = .c, .rows = .{ .{ .on = false, .at = .{ 3, 4 } }, .{ .on = true, .at = .{ 5, 6 } } }, .count = 40 };
    const json = ecs_ptr_to_json(world, ecs.id(Outer), &x).?;
    defer ecs.os.free(json);
    try testing.expectEqualStrings(
        \\{"small":7, "inner":{"on":true, "at":[1.5, -2]}, "big":-9, "kind":"c", "rows":[{"on":false, "at":[3, 4]}, {"on":true, "at":[5, 6]}], "count":40}
    , std.mem.span(json));

    try testing.expect(ecs_ptr_from_json(world, ecs.id(Outer), &x,
        \\{"small":8, "kind":"b", "inner":{"at":[9, 10]}}
    , null) != null);
    try testing.expectEqual(8, x.small);
    try testing.expectEqual(.b, x.kind);
    try testing.expectEqual(Inner{ .on = true, .at = .{ 9, 10 } }, x.inner);
    try testing.expectEqual(40, x.count);
}
