class_name ProtoLog
## ============================================================
## proto_log.gd — 协议收发调试日志 (全局静态工具类)
##
## 目的: 把每条收发的协议统一打印到控制台, 便于直接观察
##   "有没有发出去 / 有没有收到 / 为什么没反应":
##     [Proto >>] cmd=2001 ProtoCSReqLogin (23 B) 0a 03 75 73 72 ...
##     [Proto <<] cmd=2002 (45 B) 12 0a ...
##     [Proto] 未连接, 已忽略发送 cmd=2001
##
## 用法:
##     ProtoLog.send(cmd, payload, type_name)
##     ProtoLog.recv(cmd, payload)
##     ProtoLog.warn("...")   # 警告级 (未连接发送 / 未注册处理器等)
##     ProtoLog.event("...")  # 事件级 (连接状态变化等)
##
## 关闭全部日志: ProtoLog.enabled = false
## ============================================================

## 日志总开关。false 时不输出任何收发日志。
static var enabled := true

## hex 预览最多输出的字节数 (超出部分截断并标注剩余字节数)
const MAX_HEX := 64

## 记录一条发送: cmd + 类型名(可选) + 字节数 + hex 预览
static func send(cmd: int, payload: PackedByteArray, type_name: String = "") -> void:
	if not enabled:
		return
	var head := "cmd=%d" % cmd
	if type_name != "":
		head += " " + type_name
	print("[Proto >>] %s (%d B) %s" % [head, payload.size(), _hex(payload)])

## 记录一条接收: cmd + 字节数 + hex 预览
static func recv(cmd: int, payload: PackedByteArray) -> void:
	if not enabled:
		return
	print("[Proto <<] cmd=%d (%d B) %s" % [cmd, payload.size(), _hex(payload)])

## 警告级日志 (如: 未连接时尝试发送、收到未注册处理器 cmd 的消息)
static func warn(msg: String) -> void:
	push_warning("[Proto] " + msg)

## 事件级日志 (如: 连接状态变化)
static func event(msg: String) -> void:
	if not enabled:
		return
	print("[Proto] " + msg)

## hex 预览: 最多 MAX_HEX 字节, 超出截断并标注剩余字节数
static func _hex(payload: PackedByteArray) -> String:
	var n := mini(payload.size(), MAX_HEX)
	var out := ""
	for i in n:
		out += "%02x " % payload[i]
	if payload.size() > MAX_HEX:
		out += "...(+%d B)" % (payload.size() - MAX_HEX)
	return out.strip_edges()
