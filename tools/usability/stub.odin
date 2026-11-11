// The only network the session has: a loopback HTTP server that answers licence
// activation and update checks the same way every time, and the throwaway keys
// that sign what it serves. Nothing here talks to mordaunt.dev or GitHub.
package main

import "core:crypto/ed25519"
import "core:crypto/hash"
import "core:encoding/base64"
import "core:encoding/hex"
import "core:fmt"
import "core:net"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:thread"
import "core:time"

// RECEIPT_KEY is the licence key the stub's shop sells; any other is unknown.
RECEIPT_KEY :: "LEITA-USABILITY-KEY"

PAID_THROUGH :: "2027-01-01T00:00:00Z"
RELEASED :: "2027-01-01T00:00:00Z" // what the build is told it was released at (tools/usability/build)
BUILD_VERSION :: "v0.1.0"
ASSET :: "leita-window-linux-amd64"
ASSET_TEXT :: "usability fixture: not a program\n"

Stub :: struct {
	port:     int,
	mutex:    sync.Mutex,
	files:    map[string][]byte, // by path under /release/
	line:     string, // the licence the receipt key buys
	licence_pub: [32]byte,
	update_pub:  [32]byte,
	log:      string, // path
	thread:   ^thread.Thread,
	socket:   net.TCP_Socket,
}

// seed derives a throwaway private key from a label, so a session is the same
// every time. These keys are public in this source and sign nothing real.
seed :: proc(label: string, temp := context.temp_allocator) -> [32]byte {
	d := hash.hash_string(.SHA256, label, temp)
	out: [32]byte
	copy(out[:], d)
	return out
}

key_of :: proc(label: string, temp := context.temp_allocator) -> (priv: ed25519.Private_Key, pub: [32]byte) {
	s := seed(label, temp)
	_ = ed25519.private_key_set_bytes(&priv, s[:])
	ed25519.private_key_public_bytes(&priv, pub[:])
	return
}

sign :: proc(priv: ^ed25519.Private_Key, msg: []byte, allocator := context.allocator) -> []byte {
	sig := make([]byte, 64, allocator)
	ed25519.sign(priv, msg, sig)
	return sig
}

b64 :: proc(data: []byte, allocator := context.allocator) -> string {
	s, _ := base64.encode(data, allocator = allocator)
	return s
}

// licence_line is the signed line licence/FORMAT.md describes.
licence_line :: proc(priv: ^ed25519.Private_Key, allocator := context.allocator, temp := context.temp_allocator) -> string {
	payload := fmt.aprintf(
		`{{"v":1,"id":"lic_usability","email":"ada@example.com","scope":"personal","features":"pro","paidThrough":"%s","issued":"2026-10-19T12:00:00Z"}}`,
		PAID_THROUGH,
		allocator = temp,
	)
	body := fmt.aprintf("leita.%s", b64(transmute([]byte)payload, temp), allocator = allocator)
	sig := sign(priv, transmute([]byte)body, allocator)
	return fmt.aprintf("%s.%s", body, b64(sig, allocator), allocator = allocator)
}

// release_files is a signed release directory, as the lifecycle fixture writes
// one: version.txt, released.txt, the asset, sha256sums.txt and its signature.
release_files :: proc(priv: ^ed25519.Private_Key, version, released, asset: string, allocator := context.allocator, temp := context.temp_allocator) -> map[string][]byte {
	files := make(map[string][]byte, allocator)
	files[ASSET] = transmute([]byte)strings.clone(asset, allocator)
	files["version.txt"] = transmute([]byte)fmt.aprintf("%s\n", version, allocator = allocator)
	files["released.txt"] = transmute([]byte)fmt.aprintf("%s\n", released, allocator = allocator)
	names := make([dynamic]string, temp)
	for name in files {append(&names, name)}
	slice.sort(names[:])
	sums := strings.builder_make(allocator)
	for name in names {
		digest := hash.hash_bytes(.SHA256, files[name], temp)
		fmt.sbprintf(&sums, "%s  %s\n", hex.encode(digest, temp), name)
	}
	text := strings.to_string(sums)
	files["sha256sums.txt"] = transmute([]byte)text
	files["sha256sums.txt.sig"] = sign(priv, transmute([]byte)text, allocator)
	return files
}

// stub_start listens on a loopback port and serves from a thread of its own.
stub_start :: proc(s: ^Stub, log: string, update: string, allocator := context.allocator) -> bool {
	s.log = log
	lpriv, lpub := key_of("leita-usability-licence")
	upriv, upub := key_of("leita-usability-update")
	s.licence_pub, s.update_pub = lpub, upub
	s.line = licence_line(&lpriv, allocator)
	version, released, asset := BUILD_VERSION, RELEASED, ASSET_TEXT
	if update == "newer" {
		// A different file, which is what makes a release newer to an update check.
		version, released, asset = "v0.2.0", "2027-01-15T00:00:00Z", "usability fixture: not a program, second edition\n"
	}
	s.files = release_files(&upriv, version, released, asset, allocator)
	sock, err := net.listen_tcp({net.IP4_Loopback, 0})
	if err != nil {
		fmt.eprintfln("usability: cannot listen on loopback: %v", err)
		return false
	}
	s.socket = sock
	ep, _ := net.bound_endpoint(sock)
	s.port = ep.port
	s.thread = thread.create_and_start_with_poly_data(s, serve)
	return true
}

@(private = "file")
serve :: proc(s: ^Stub) {
	for {
		client, _, err := net.accept_tcp(s.socket)
		if err != nil {return}
		handle(s, client)
		net.close(client)
	}
}

@(private = "file")
handle :: proc(s: ^Stub, client: net.TCP_Socket, temp := context.temp_allocator) {
	net.set_option(client, .Receive_Timeout, 3 * time.Second)
	buf := make([dynamic]byte, temp)
	chunk: [4096]byte
	head_end := -1
	for head_end < 0 && len(buf) < 1 << 20 {
		n, err := net.recv_tcp(client, chunk[:])
		if err != nil || n == 0 {break}
		append(&buf, ..chunk[:n])
		head_end = strings.index(string(buf[:]), "\r\n\r\n")
	}
	if head_end < 0 {return}
	head := strings.clone(string(buf[:head_end]), temp)
	lines := strings.split_lines(head, temp)
	request := strings.split(lines[0], " ", temp)
	if len(request) < 2 {return}
	length := 0
	for l in lines[1:] {
		if strings.has_prefix(strings.to_lower(l, temp), "content-length:") {
			length, _ = strconv.parse_int(strings.trim_space(l[len("content-length:"):]))
		}
	}
	body_at := head_end + 4
	for len(buf) - body_at < length && len(buf) < 1 << 20 {
		n, err := net.recv_tcp(client, chunk[:])
		if err != nil || n == 0 {break}
		append(&buf, ..chunk[:n])
	}
	body := string(buf[body_at:min(len(buf), body_at + length)])
	status, reply := 404, `{"error":"not found"}`
	data: []byte
	path := request[1]
	switch {
	case request[0] == "POST" && strings.has_prefix(path, "/activate"):
		if strings.contains(body, fmt.aprintf(`"%s"`, RECEIPT_KEY, allocator = temp)) {
			status, reply = 200, fmt.aprintf(`{{"licence":"%s"}}`, s.line, allocator = temp)
		} else {
			reply = `{"error":"unknown","message":"This licence key is not one the shop sold."}`
		}
	case request[0] == "GET" && strings.has_prefix(path, "/release/"):
		name := path[len("/release/"):]
		if q := strings.index_byte(name, '?'); q >= 0 {name = name[:q]}
		if file, found := s.files[name]; found {
			status, data = 200, file
		}
	}
	if data == nil {data = transmute([]byte)reply}
	text := fmt.aprintf(
		"HTTP/1.1 %d %s\r\nContent-Type: application/octet-stream\r\nContent-Length: %d\r\nConnection: close\r\n\r\n",
		status, "OK" if status == 200 else "Not Found", len(data),
		allocator = temp,
	)
	net.send_tcp(client, transmute([]byte)text)
	net.send_tcp(client, data)
	sync.guard(&s.mutex)
	f, err := os.open(s.log, {.Write, .Create, .Append}, os.Permissions_Read_Write_All)
	if err == nil {
		fmt.fprintfln(f, "%s %s -> %d", request[0], path, status)
		os.close(f)
	}
}
