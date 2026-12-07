// JSON-RPC 2.0 / LSP stdio framing (`Content-Length` headers) and JSON string escaping.
module kit_candidates::jsonrpc;
import std::io, std::math;

// c3fmt off: c3fmt 0.3.4 does not know `excuse` and indents it
<* Faults returned while decoding a `Content-Length` framed stream. *>
excuse INVALID_FRAME;
// c3fmt on

<* Maximum accepted payload size of one framed JSON-RPC message, in bytes (64 MiB). *>
const sz MAX_FRAME_BYTES = 64 * 1024 * 1024;

<*
 Incremental decoder for `Content-Length: <n>\r\n...\r\n\r\n<payload>` framed messages.
 Feed incoming chunks with `feed` and pull complete UTF-8 JSON payloads with `next_frame`.
*>
struct FrameReader {
	DString buffer;
	sz pos; // unread byte offset inside `buffer`
}

<* Initialize a frame reader backed by `allocator`; release with `free`. *>
fn void FrameReader.init(&self, Allocator allocator) {
	self.buffer.init(allocator);
	self.pos = 0;
}

<* Release the reader's internal buffer. *>
fn void FrameReader.free(&self) {
	self.buffer.free();
	self.pos = 0;
}

<* Append raw bytes from an input stream into the reader's buffer. *>
fn void FrameReader.feed(&self, char[] bytes) {
	if (!bytes.len) return;
	if (self.pos > 0 && self.pos >= self.buffer.len()) {
		self.buffer.clear();
		self.pos = 0;
	} else if (self.pos >= 4096 && self.pos * 2 >= self.buffer.len()) {
		compact_reader(self);
	}
	self.buffer.append((String)bytes);
}

<*
 Extract the next complete framed JSON payload into `allocator`.
 Returns `NOT_FOUND` when more bytes are needed, or `INVALID_FRAME` when headers are malformed or exceed
 `MAX_FRAME_BYTES`.
*>
fn String? FrameReader.next_frame(&self, Allocator allocator) {
	String unread = self.buffer.str_view()[self.pos..];
	if (!unread.len) return NOT_FOUND~;

	sz header_end;
	sz sep_len;
	if (!find_header_end(unread, &header_end, &sep_len)) {
		if (unread.len > 16384) return INVALID_FRAME~;
		return NOT_FOUND~;
	}

	sz content_length = parse_content_length(unread[:header_end])!;
	sz body_start = header_end + sep_len;
	if (unread.len - body_start < content_length) return NOT_FOUND~;

	String payload = unread[body_start:content_length].copy(allocator);
	self.pos += body_start + content_length;
	if (self.pos >= self.buffer.len()) {
		self.buffer.clear();
		self.pos = 0;
	}
	return payload;
}

<* Encode `body` with an LSP `Content-Length` header into `allocator`; caller frees the returned string. *>
fn String frame_message(Allocator allocator, String body) {
	return string::format(allocator, "Content-Length: %d\r\n\r\n%s", body.len, body);
}

<*
 Append `value` as a properly escaped JSON string literal (including enclosing quotes) to `out`.
 Escapes quotes, backslashes, and all ASCII control characters (`< 0x20`).
*>
fn void append_json_string(DString* out, String value) {
	out.append_char('"');
	foreach (char c : value) {
		switch (c) {
			case '"': out.append(`\"`);
			case '\\': out.append(`\\`);
			case '\b': out.append(`\b`);
			case '\f': out.append(`\f`);
			case '\n': out.append(`\n`);
			case '\r': out.append(`\r`);
			case '\t': out.append(`\t`);
			default:
				if (c < 0x20) {
					out.appendf("\\u%04x", (uint)c);
				} else {
					out.append_char(c);
				}
		}
	}
	out.append_char('"');
}

fn void compact_reader(FrameReader* self) @private {
	String view = self.buffer.str_view();
	sz remain = view.len - self.pos;
	if (remain > 0) {
		char* dst = (char*)view.ptr;
		mem::move(dst, dst + self.pos, remain);
	}
	self.buffer.chop(remain);
	self.pos = 0;
}

fn bool find_header_end(String s, sz* header_end, sz* sep_len) @private {
	for (sz i = 0; i < s.len; i++) {
		if (i + 3 < s.len && s[i] == '\r' && s[i + 1] == '\n' && s[i + 2] == '\r' && s[i + 3] == '\n') {
			*header_end = i;
			*sep_len = 4;
			return true;
		}
		if (i + 1 < s.len && s[i] == '\n' && s[i + 1] == '\n') {
			*header_end = i;
			*sep_len = 2;
			return true;
		}
	}
	return false;
}

fn sz? parse_content_length(String headers) @private {
	bool found = false;
	sz value = 0;
	sz start = 0;
	while (start <= headers.len) {
		sz end = start;
		while (end < headers.len && headers[end] != '\n') end++;
		String line = headers[start:end - start].trim(" \t\r");
		if (line.len) {
			sz? colon = line.index_of_char(':');
			if (catch colon) return INVALID_FRAME~;
			String name = line[:colon].trim(" \t");
			String raw = line[colon + 1..].trim(" \t");
			if (name.compare_to_ignore_case("Content-Length") == 0) {
				long? parsed = raw.to_long();
				if (catch parsed) return INVALID_FRAME~;
				if (parsed < 0 || parsed > MAX_FRAME_BYTES) return INVALID_FRAME~;
				value = (sz)parsed;
				found = true;
			}
		}
		start = end + 1;
	}
	if (!found) return INVALID_FRAME~;
	return value;
}
