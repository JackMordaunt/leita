package main

import "core:encoding/json"

json_marshal :: proc(v: any, temp := context.temp_allocator) -> ([]byte, json.Marshal_Error) {
	return json.marshal(v, {}, temp)
}
