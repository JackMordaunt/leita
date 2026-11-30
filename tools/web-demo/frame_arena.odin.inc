package ops
import "core:mem"
POISON_FRAMES :: false
FRAME_POISON :: byte(0xdd)
Frame_Arena :: struct { arena: mem.Dynamic_Arena }
frame_arena_init :: proc(a: ^Frame_Arena) -> mem.Allocator_Error { mem.dynamic_arena_init(&a.arena); return nil }
frame_arena_destroy :: proc(a: ^Frame_Arena) { mem.dynamic_arena_destroy(&a.arena) }
frame_arena_allocator :: proc(a: ^Frame_Arena) -> mem.Allocator { return mem.dynamic_arena_allocator(&a.arena) }
frame_arena_reset :: proc(a: ^Frame_Arena) { mem.dynamic_arena_free_all(&a.arena) }
frame_arena_used :: proc(a: ^Frame_Arena) -> int { return 0 }
frame_arena_reserved :: proc(a: ^Frame_Arena) -> int { return 0 }
