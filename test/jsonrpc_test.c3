module jsonrpc_test @test;
import kit_candidates::jsonrpc, std::io;

fn void append_json_string_escapes_special_and_control_characters() {
	DString out;
	out.init(mem);
	defer out.free();

	jsonrpc::append_json_string(&out, "hi \"c3\"\n\t\\path\r\x01\u3042");
	test::eq(out.str_view(), `"hi \"c3\"\n\t\\path\r\u0001` +++ "\u3042" +++ `"`);
}

fn void frame_message_prepends_byte_length_header() {
	String body = "{\"msg\":\"\u3042\"}"; // 3-byte UTF-8 character
	String framed = jsonrpc::frame_message(mem, body);
	defer framed.free(mem);

	String expected = string::format(mem, "Content-Length: %d\r\n\r\n%s", body.len, body);
	defer expected.free(mem);
	test::eq(framed, expected);
}

fn void frame_reader_decodes_single_and_batched_frames() {
	jsonrpc::FrameReader reader;
	reader.init(mem);
	defer reader.free();

	String a = jsonrpc::frame_message(mem, `{"id":1}`);
	defer a.free(mem);
	String b = jsonrpc::frame_message(mem, `{"id":2,"text":"hello"}`);
	defer b.free(mem);

	reader.feed((char[])a);
	reader.feed((char[])b);

	String first = reader.next_frame(mem)!!;
	defer first.free(mem);
	test::eq(first, `{"id":1}`);

	String second = reader.next_frame(mem)!!;
	defer second.free(mem);
	test::eq(second, `{"id":2,"text":"hello"}`);

	String? empty = reader.next_frame(mem);
	test::@check(@catch(empty) == NOT_FOUND);
}

fn void frame_reader_handles_byte_by_byte_streaming_and_extra_headers() {
	jsonrpc::FrameReader reader;
	reader.init(mem);
	defer reader.free();

	String wire = "Content-Type: application/vscode-jsonrpc; charset=utf-8\r\ncontent-length: 13\r\n\r\n{\"ok\":true  }";
	for (sz i = 0; i < wire.len - 1; i++) {
		reader.feed((char[])wire[i:1]);
		String? partial = reader.next_frame(mem);
		test::@check(@catch(partial) == NOT_FOUND);
	}
	reader.feed((char[])wire[wire.len - 1:1]);
	String payload = reader.next_frame(mem)!!;
	defer payload.free(mem);
	test::eq(payload, `{"ok":true  }`);
}

fn void frame_reader_accepts_lf_headers_and_rejects_malformed_headers() {
	jsonrpc::FrameReader reader;
	reader.init(mem);
	defer reader.free();

	reader.feed((char[])"Content-Length: 2\n\n{}");
	String ok = reader.next_frame(mem)!!;
	defer ok.free(mem);
	test::eq(ok, "{}");

	reader.feed((char[])"Content-Length: -5\r\n\r\n");
	String? bad = reader.next_frame(mem);
	test::@check(@catch(bad) == jsonrpc::INVALID_FRAME);
}
