extends Node
## WebSocket 协议通信客户端（与 UI 解耦）。
##
## 职责：
##   - 持有 WebSocketPeer 并逐帧轮询（Godot 的 WebSocket 必须 poll 才会收发数据）
##   - 用 ProtoPackage 对收发的字节流做 "cmd + protocol" 拆包 / 封装
##   - 向上层暴露信号：signal_connected / signal_disconnected / signal_message(cmd, payload)
##
## 上层（如协议测试 UI）只需连接信号并调用 connect_to_url() / send()，
## 不必关心底层字节序列的组装与解析。

const ProtoCmdRes = preload("res://scripts/proto_res/proto_cmd.gd")
const ProtoHeadRes = preload("res://scripts/proto_res/proto_message_head.gd")

## 连接建立时触发
signal signal_connected
## 连接断开时触发（无论主动断开还是远端关闭）
signal signal_disconnected
## 收到一条协议消息时触发。cmd 为协议号，payload 为已拆出的协议体字节。
signal signal_message(cmd: int, payload: PackedByteArray)

var socket := WebSocketPeer.new()
var _connected := false

## 是否已连接（仅表示本地已建立连接，不保证服务器应用层握手成功）
## 注意：不能命名为 is_connected()，那会与原生 Object.is_connected(StringName, Callable) 冲突
func is_socket_connected() -> bool:
	return _connected

## 发起连接。url 形如 "wss://host:port"
func connect_to_url(url: String) -> int:
	var err := socket.connect_to_url(url)
	if err != OK:
		push_error("WsProtoClient: connect_to_url failed: %s" % err)
	return err

## 主动断开连接。之后 WebSocket 进入 CLOSED 状态。
func close() -> void:
	socket.close()

## 发送一条协议消息。cmd 为协议号，payload 为已序列化的协议体字节。
## 返回 true 表示发送成功（已写入发送队列）。
func send(cmd: int, payload: PackedByteArray) -> bool:
	if not _connected:
		ProtoLog.warn("未连接, 已忽略发送 cmd=%d" % cmd)
		return false
	var head := ProtoHeadRes.ProtoPackage.new()
	head.set_cmd(cmd)
	head.set_protocol(payload)
	var wire := head.to_bytes()
	var err := socket.put_packet(wire)
	if err != OK:
		push_error("WsProtoClient: send failed: %s" % err)
		return false
	ProtoLog.send(cmd, wire)
	return true

func _process(_delta: float) -> void:
	_poll()

func _poll() -> void:
	socket.poll()
	var state := socket.get_ready_state()
	match state:
		WebSocketPeer.STATE_OPEN:
			if not _connected:
				_connected = true
				ProtoLog.event("连接已建立")
				signal_connected.emit()
			while socket.get_available_packet_count():
				var packet := socket.get_packet()
				_handle_packet(packet)
		WebSocketPeer.STATE_CLOSING:
			pass
		WebSocketPeer.STATE_CLOSED:
			if _connected:
				_connected = false
				signal_disconnected.emit()
			var code := socket.get_close_code()
			if code != -1:
				print("WsProtoClient: 连接已关闭 code=%d" % code)

func _handle_packet(packet: PackedByteArray) -> void:
	var head := ProtoHeadRes.ProtoPackage.new()
	var err := head.from_bytes(packet)
	if err != ProtoCmdRes.PB_ERR.NO_ERRORS:
		push_warning("WsProtoClient: 协议头解包失败 err=%d" % err)
		return
	var cmd: int = head.get_cmd()
	var payload := head.get_protocol()
	ProtoLog.recv(cmd, payload)
	signal_message.emit(cmd, payload)
