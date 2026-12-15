extends SceneTree

const ProtoExampleScript = preload("res://scripts/proto_res/proto_example.gd")
const ProtoHeadRes = preload("res://scripts/proto_res/proto_message_head.gd")

func _init() -> void:
	print("=== Test 1: GDScript null conversion semantics ===")
	var nil_val = null
	print("int(null) -> ", _safe_int(nil_val))
	print("str(null) -> ", _safe_str(nil_val))
	print("bool(null) -> ", _safe_bool(nil_val))

	print("\n=== Test 2: message instance property list ===")
	var msg = ProtoExampleScript.ProtoCSResLogin.new()
	var props = msg.get_property_list()
	for prop in props:
		var pname: String = prop["name"]
		print("  property: '", pname, "'  begins_with_underscore=", pname.begins_with("_"))

	print("\n=== Test 3: _decode_message emulation ===")
	# Build a real ProtoCSResLogin, set fields, pack, unpack
	msg.set_ret(0)
	msg.set_sessionId("abc123")
	msg.set_serverVersion("1.0.0")
	var inner: PackedByteArray = msg.to_bytes()
	print("inner bytes size: ", inner.size())

	# Now emulate what _decode_message does
	var msg2 = ProtoExampleScript.ProtoCSResLogin.new()
	var err = msg2.from_bytes(inner)
	print("from_bytes err: ", err)

	var result := {}
	for prop in msg2.get_property_list():
		var prop_name: String = prop["name"]
		if prop_name.begins_with("_"):
			continue
		var prop_value = msg2.get(prop_name)
		if prop_value != null:
			result[prop_name] = prop_value

	print("decoded result keys: ", result.keys())
	print("decoded result: ", result)
	print("result.get('ret') -> ", result.get("ret"))
	print("result.get('sessionId') -> ", result.get("sessionId"))
	print("result.get('data') -> ", result.get("data"))

	quit()

func _safe_int(v) -> String:
	if v == null:
		return "<null/nil>"
	return str(int(v))

func _safe_str(v) -> String:
	if v == null:
		return "<null/nil>"
	return str(v)

func _safe_bool(v) -> String:
	if v == null:
		return "<null/nil>"
	return str(bool(v))
