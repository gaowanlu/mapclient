extends Node
# net.gd — WebSocket 传输层: 持有 WebSocketPeer 并逐帧轮询 (Godot 必须手动 poll 才会收发数据),
# 用 ProtoAdapter 对收发的字节流做 "cmd + protocol" 拆包 / 封装, 向上层暴露回调注册。

const Config = preload("res://scripts/map3d/config.gd")

const ProtoAdapterScript = preload("res://scripts/map3d/proto_adapter.gd")

## 共享状态节点 (持有 conn: WebSocketPeer)。由 orchestrator 通过 init() 注入。
var _state: Node
## 协议编解码适配器 (无状态, 自持一个实例)。
var _proto: RefCounted
## 上一次轮询到的连接状态 (用于在跳变时触发一次 on_open/on_close 回调)。
var _connected := false

var _manual_close_pending := false ## 手动断开已请求但尚未进入 CLOSED (连接中/已连接时触发 close 回调)

var _msg_handlers := {}      # cmd -> Callable
var _open_cbs: Array = []
var _close_cbs: Array = []
var _error_cbs: Array = []
var _fail_cbs: Array = []    # 解包/分发异常
var _sent_cbs: Array = []    # 发送成功后回调 (用于刷新 SEQ 遥测)

func _init() -> void:
	_proto = ProtoAdapterScript.new()

## 返回协议编解码适配器实例。
func get_proto_adapter() -> RefCounted:
	return _proto

## 注入共享状态节点 (持有 conn)。由 orchestrator 在创建 net 后调用。
func init(state: Node) -> void:
	_state = state

## 注册消息处理。cmd 为协议号, handler 收 (cmd, payload) 两个参数。
func on_message(cmd: int, handler: Callable) -> void:
	_msg_handlers[cmd] = handler

func on_open(h: Callable) -> void:
	_open_cbs.append(h)

func on_close(h: Callable) -> void:
	_close_cbs.append(h)

func on_error(h: Callable) -> void:
	_error_cbs.append(h)

func on_decode_fail(h: Callable) -> void:
	_fail_cbs.append(h)

func on_sent(h: Callable) -> void:
	_sent_cbs.append(h)

## 当前持有的 WebSocketPeer (来自 state.conn)。未连接时为 null。
func _socket() -> WebSocketPeer:
	if _state == null:
		return null
	return _state.conn

## 是否已连接 (仅表示本地已建立连接, 不保证服务器应用层握手成功)。
## 注意: 不能命名为 is_connected(), 那会与原生 Object.is_connected(StringName, Callable) 冲突。
func is_socket_connected() -> bool:
	var ws := _socket()
	return ws != null and ws.get_ready_state() == WebSocketPeer.STATE_OPEN

## 是否处于连接生命周期中 (连接中/已连接/关闭中)。手动断开与重复连接守卫用此判断,
## 仅用 is_socket_connected() 会把"连接中"误判为可重连, 覆盖尚未建立的 socket。
func is_socket_active() -> bool:
	var ws := _socket()
	if ws == null:
		return false
	var state := ws.get_ready_state()
	return state == WebSocketPeer.STATE_CONNECTING or state == WebSocketPeer.STATE_OPEN or state == WebSocketPeer.STATE_CLOSING

## 发起连接。url 形如 "wss://host:port"。
## 连接是异步的: 这里只发起握手, 实际状态在 _poll() 中检测并触发 on_open/on_close。
## 注意: 不能命名为 connect(), 那会与原生 Object.connect(StringName, Callable, int) 冲突。
func open(url: String) -> void:
	if _state == null:
		push_error("Net: 未注入 state 节点, 无法连接")
		_dispatch_error("state not injected")
		return
	if Config.DEBUG_LOG:
		print("[Net] 正在连接 " + url)
	var ws := WebSocketPeer.new()
	var err := ws.connect_to_url(url)
	if err != OK:
		push_error("Net: connect_to_url failed: %d" % err)
		_dispatch_error("connect_to_url failed: %d" % err)
		return
	_state.conn = ws
	_manual_close_pending = false
	if Config.DEBUG_LOG:
		print("[Net] connect_to_url 调用成功, 等待 _poll 检测连接状态")

## 主动断开连接。之后 WebSocket 进入 CLOSED 状态。
func close() -> void:
	var ws := _socket()
	if ws == null or ws.get_ready_state() == WebSocketPeer.STATE_CLOSED:
		return
	_manual_close_pending = true
	ws.close()

## 发送一条协议消息。type_name 为消息类型名 (如 "ProtoCSReqLogin"), obj 为字段字典, cmd 为协议号。
## 未连接或连接状态非 OPEN 时直接返回。
func send(type_name: String, obj: Dictionary, cmd: int) -> void:
	var ws := _socket()
	if ws == null:
		ProtoLog.warn("未连接, 已忽略发送 cmd=%d (%s): socket 为 null" % [cmd, type_name])
		return
	var state := ws.get_ready_state()
	if state != WebSocketPeer.STATE_OPEN:
		ProtoLog.warn("未连接, 已忽略发送 cmd=%d (%s): 连接状态=%d" % [cmd, type_name, state])
		return
	var pkg: PackedByteArray = _proto.encode(cmd, type_name, obj)
	if pkg.is_empty():
		push_warning("Net: 消息 %s 编码失败" % type_name)
		return
	var err := ws.put_packet(pkg)
	if err != OK:
		push_error("Net: send failed: %d" % err)
		return
	if Config.DEBUG_LOG:
		print("[Net] → 已发送 cmd=%d (%s), 字节数=%d" % [cmd, type_name, pkg.size()])
	for h in _sent_cbs:
		h.call()

func _process(_delta: float) -> void:
	_poll()

func _poll() -> void:
	var ws := _socket()
	if ws == null:
		return
	ws.poll()
	var state := ws.get_ready_state()
	match state:
		WebSocketPeer.STATE_OPEN:
			if not _connected:
				_connected = true
				if Config.DEBUG_LOG:
					print("[Net] ✓ 连接已建立")
				_dispatch_open()
			while ws.get_available_packet_count():
				_handle_packet(ws.get_packet())
		WebSocketPeer.STATE_CLOSING:
			pass
		WebSocketPeer.STATE_CLOSED:
			# _connected 只在 OPEN 后置位; 手动断开发生在连接中时靠 _manual_close_pending
			# 触发一次 on_close, 否则上层不会收到"已断开"通知而残留 connecting 状态。
			if _connected or _manual_close_pending:
				_connected = false
				_manual_close_pending = false
				var code := ws.get_close_code()
				var reason := ws.get_close_reason()
				if Config.DEBUG_LOG:
					print("[Net] ✗ 连接已断开 code=%d %s" % [code, reason])
				_dispatch_close(code, reason)

func _handle_packet(packet: PackedByteArray) -> void:
	var decoded: Dictionary = _proto.decode(packet)
	if decoded.is_empty():
		for h in _fail_cbs:
			h.call("decode failed")
		return
	var cmd: int = decoded.cmd
	var payload: PackedByteArray = decoded.protocol
	if Config.DEBUG_LOG:
		print("[Net] ← 收到 cmd=%d, 字节数=%d" % [cmd, payload.size()])
	if _msg_handlers.has(cmd):
		_msg_handlers[cmd].call(cmd, payload)
	else:
		if Config.DEBUG_LOG:
			print("[Net] ⚠ cmd=%d 无处理器, 已丢弃" % cmd)

func _dispatch_open() -> void:
	if Config.DEBUG_LOG:
		print("[Net] 连接已建立 (回调)")
	for h in _open_cbs:
		h.call()

func _dispatch_close(code: int, reason: String) -> void:
	if Config.DEBUG_LOG:
		print("[Net] 连接已断开 code=%d %s (回调)" % [code, reason])
	for h in _close_cbs:
		h.call(code, reason)

func _dispatch_error(err: String) -> void:
	if Config.DEBUG_LOG:
		print("[Net] 错误: " + err)
	for h in _error_cbs:
		h.call(err)
