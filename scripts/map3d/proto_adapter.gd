extends RefCounted
# ============================================================
# proto_adapter.gd — 协议编解码适配 (镜像 3d-shooter/src/proto.js)
#
# 职责: 把 3d-shooter 的 protobufjs 运行时 (window.protobuf) 替换为
#   项目已有的 `scripts/proto_res/` 生成代码 (godobuf addon 产出), 对上层
#   (net.gd / game_main.gd) 暴露与 proto.js 完全一致的编解码语义:
#     · encode(cmd, type_name, obj) -> PackedByteArray  (消息体 + ProtoPackage 信封)
#     · decode(bytes) -> {cmd, protocol}                (拆信封)
#   以及按类型名取消息实例 (等价 protobufjs 的 root.lookupType(...).decode(...))。
#
# 与 proto.js 的差异 (GDScript 限制):
#   · JS 用 `root.lookupType("avant.ProtoCSReqLogin")` 动态取类型; GDScript 不能
#     按字符串动态取内部类, 故用静态注册表 _registry (类型名 -> 消息类), 与
#     scenes/proto_test/proto_test_ui.gd 的 _class_registry 同一套路。
#   · JS 的 type.encode(type.create(obj)) 用反射写字段; 这里用各消息类的
#     set_<field>() 访问器 (proto_res 生成代码自带)。
#
# 无状态: 注册表由 _init() 一次性构建; 多个消费者各自 new() 一个实例即可。
# ============================================================

const ProtoHeadRes = preload("res://scripts/proto_res/proto_message_head.gd")
const ProtoExampleScript = preload("res://scripts/proto_res/proto_example.gd")

## 类型名 -> 消息类 (静态注册表)。
## 键与 proto.js 导出的 T_* 常量一一对应 (T_Login -> "ProtoCSReqLogin", ...)。
var _registry := {}

func _init() -> void:
	_registry["ProtoCSReqLogin"] = ProtoExampleScript.ProtoCSReqLogin
	_registry["ProtoCSResLogin"] = ProtoExampleScript.ProtoCSResLogin
	_registry["ProtoCSMapNotifyInitData"] = ProtoExampleScript.ProtoCSMapNotifyInitData
	_registry["ProtoCSReqMapPing"] = ProtoExampleScript.ProtoCSReqMapPing
	_registry["ProtoCSResMapPong"] = ProtoExampleScript.ProtoCSResMapPong
	_registry["ProtoCSReqMapInput"] = ProtoExampleScript.ProtoCSReqMapInput
	_registry["ProtoCSMapNotifyStateData"] = ProtoExampleScript.ProtoCSMapNotifyStateData
	_registry["ProtoCSMapEnterReq"] = ProtoExampleScript.ProtoCSMapEnterReq
	_registry["ProtoCSMapEnterRes"] = ProtoExampleScript.ProtoCSMapEnterRes
	_registry["ProtoCSMapLeaveReq"] = ProtoExampleScript.ProtoCSMapLeaveReq
	_registry["ProtoCSMapLeaveRes"] = ProtoExampleScript.ProtoCSMapLeaveRes
	_registry["ProtoCSMap3DNotifyInitData"] = ProtoExampleScript.ProtoCSMap3DNotifyInitData
	_registry["ProtoCSReqMap3DPing"] = ProtoExampleScript.ProtoCSReqMap3DPing
	_registry["ProtoCSResMap3DPong"] = ProtoExampleScript.ProtoCSResMap3DPong
	_registry["ProtoCSReqMap3DInput"] = ProtoExampleScript.ProtoCSReqMap3DInput
	_registry["ProtoCSMap3DNotifyStateData"] = ProtoExampleScript.ProtoCSMap3DNotifyStateData
	_registry["ProtoCSMap3DEnterReq"] = ProtoExampleScript.ProtoCSMap3DEnterReq
	_registry["ProtoCSMap3DEnterRes"] = ProtoExampleScript.ProtoCSMap3DEnterRes
	_registry["ProtoCSMap3DLeaveReq"] = ProtoExampleScript.ProtoCSMap3DLeaveReq
	_registry["ProtoCSMap3DLeaveRes"] = ProtoExampleScript.ProtoCSMap3DLeaveRes
	_registry["ProtoCSReqMap3DShoot"] = ProtoExampleScript.ProtoCSReqMap3DShoot
	_registry["ProtoCSResMap3DShoot"] = ProtoExampleScript.ProtoCSResMap3DShoot
	_registry["ProtoCSMap3DNotifyBullet"] = ProtoExampleScript.ProtoCSMap3DNotifyBullet
	_registry["ProtoCSMap3DNotifyHitPlayer"] = ProtoExampleScript.ProtoCSMap3DNotifyHitPlayer
	_registry["ProtoCSMap3DNotifyPlayerHurt"] = ProtoExampleScript.ProtoCSMap3DNotifyPlayerHurt
	_registry["ProtoCSMap3DNotifyMapData"] = ProtoExampleScript.ProtoCSMap3DNotifyMapData
	_registry["ProtoCSMap3DNotifyBulletWallHit"] = ProtoExampleScript.ProtoCSMap3DNotifyBulletWallHit
	_registry["ProtoCSReqMap3DChat"] = ProtoExampleScript.ProtoCSReqMap3DChat
	_registry["ProtoCSMap3DNotifyChat"] = ProtoExampleScript.ProtoCSMap3DNotifyChat
	_registry["ProtoCSReqMap3DSleep"] = ProtoExampleScript.ProtoCSReqMap3DSleep
	_registry["ProtoCSMap3DNotifySleep"] = ProtoExampleScript.ProtoCSMap3DNotifySleep
	_registry["ProtoCSReqCreateUser"] = ProtoExampleScript.ProtoCSReqCreateUser
	_registry["ProtoCSResCreateUser"] = ProtoExampleScript.ProtoCSResCreateUser

## 按类型名取消息实例 (等价 protobufjs 的 root.lookupType(name).create())。
## 未识别的类型名返回 null (与 proto_test_ui.gd 的 _make_message_instance 一致)。
func make_message(type_name: String) -> Object:
	if not _registry.has(type_name):
		push_warning("ProtoAdapter: 未识别的消息类型: %s" % type_name)
		return null
	return _registry[type_name].new()

## 把 {cmd, type_name, obj} 编成要发送的字节流 (与 proto.js 的 encode() 一致):
##   1. 用 obj 的键值调用消息类的 set_<field>() 写字段 (proto3 语义: 默认值不写入);
##   2. msg.to_bytes() 得消息体;
##   3. 套 ProtoPackage 信封 (cmd + protocol) 再 to_bytes()。
func encode(cmd: int, type_name: String, obj: Dictionary) -> PackedByteArray:
	var msg := make_message(type_name)
	if msg == null:
		return PackedByteArray()
	for key in obj:
		var setter := "set_" + str(key)
		if msg.has_method(setter):
			msg.call(setter, obj[key])
		else:
			push_warning("ProtoAdapter: 消息 %s 没有字段 %s" % [type_name, key])
	var inner: PackedByteArray = msg.to_bytes()
	var head := ProtoHeadRes.ProtoPackage.new()
	head.set_cmd(cmd)
	head.set_protocol(inner)
	return head.to_bytes()

## 把收到的字节流解成 {cmd, protocol} (与 proto.js 的 decode() 一致)。
## 解包失败返回 {} (空字典), 调用方用 is_empty() 判断。
func decode(bytes: PackedByteArray) -> Dictionary:
	var head := ProtoHeadRes.ProtoPackage.new()
	var err := head.from_bytes(bytes)
	if err != ProtoHeadRes.PB_ERR.NO_ERRORS:
		push_warning("ProtoAdapter: 协议头解包失败 err=%d" % err)
		return {}
	return {"cmd": head.get_cmd(), "protocol": head.get_protocol()}

## 按类型名解码指定字节流 (等价 protobufjs 的 T_*.decode(bytes))。
## 返回带 getter 的消息实例; 失败返回 null。
func decode_message(bytes: PackedByteArray, type_name: String) -> Object:
	var msg := make_message(type_name)
	if msg == null:
		return null
	var err: int = msg.from_bytes(bytes)
	if err != ProtoHeadRes.PB_ERR.NO_ERRORS:
		push_warning("ProtoAdapter: 消息 %s 解码失败 err=%d" % [type_name, err])
		return null
	return msg
