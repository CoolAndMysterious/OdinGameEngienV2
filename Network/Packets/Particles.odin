package Packets

Header :: struct {
    deletes: u32,
    creates: u32,
    moves:   u32,
}

Delete :: struct {
    entity: u32,
}
Create :: struct {
    entity: u32,
    x, y, z: f32,
}
Move :: struct {
    entity: u32,
    x, y, z: f32,
}

#assert(ODIN_ENDIAN == .Little)

#assert(size_of(Header) == 12)
#assert(size_of(Delete) == 4)
#assert(size_of(Create) == 16)
#assert(size_of(Move)   == 16)

Size :: proc(h: Header) -> uint {

    return size_of(Header) +
           uint(h.deletes) * size_of(Delete) +
           uint(h.creates) * size_of(Create) +
           uint(h.moves)   * size_of(Move)
}


// ================================================
// Access Packet Records
// ================================================

Records :: proc( data: [^]u8, h: Header, ) -> ([]Delete, []Create, []Move) {

    d := cast([^]Delete)(data[size_of(Header):])
    c := cast([^]Create)(d[h.deletes:])
    m := cast([^]Move)(c[h.creates:])

    return d[:h.deletes], c[:h.creates], m[:h.moves]
}