#
# BSD 3-Clause License
#
# Copyright (c) 2018 - 2026, Oleg Malyavkin
# All rights reserved.
#
# Redistribution and use in source and binary forms, with or without
# modification, are permitted provided that the following conditions are met:
#
# * Redistributions of source code must retain the above copyright notice, this
#   list of conditions and the following disclaimer.
#
# * Redistributions in binary form must reproduce the above copyright notice,
#   this list of conditions and the following disclaimer in the documentation
#   and/or other materials provided with the distribution.
#
# * Neither the name of the copyright holder nor the names of its
#   contributors may be used to endorse or promote products derived from
#   this software without specific prior written permission.
#
# THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS"
# AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE
# IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
# DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE LIABLE
# FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL
# DAMAGES (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR
# SERVICES; LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER
# CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY,
# OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
# OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

# DEBUG_TAB redefine this "  " if you need, example: const DEBUG_TAB = "\t"

const PROTO_VERSION = 3

const DEBUG_TAB : String = "  "

enum PB_ERR {
	NO_ERRORS = 0,
	VARINT_NOT_FOUND = -1,
	REPEATED_COUNT_NOT_FOUND = -2,
	REPEATED_COUNT_MISMATCH = -3,
	LENGTHDEL_SIZE_NOT_FOUND = -4,
	LENGTHDEL_SIZE_MISMATCH = -5,
	PACKAGE_SIZE_MISMATCH = -6,
	UNDEFINED_STATE = -7,
	PARSE_INCOMPLETE = -8,
	REQUIRED_FIELDS = -9
}

enum PB_DATA_TYPE {
	INT32 = 0,
	SINT32 = 1,
	UINT32 = 2,
	INT64 = 3,
	SINT64 = 4,
	UINT64 = 5,
	BOOL = 6,
	ENUM = 7,
	FIXED32 = 8,
	SFIXED32 = 9,
	FLOAT = 10,
	FIXED64 = 11,
	SFIXED64 = 12,
	DOUBLE = 13,
	STRING = 14,
	BYTES = 15,
	MESSAGE = 16,
	MAP = 17
}

const DEFAULT_VALUES_2 = {
	PB_DATA_TYPE.INT32: null,
	PB_DATA_TYPE.SINT32: null,
	PB_DATA_TYPE.UINT32: null,
	PB_DATA_TYPE.INT64: null,
	PB_DATA_TYPE.SINT64: null,
	PB_DATA_TYPE.UINT64: null,
	PB_DATA_TYPE.BOOL: null,
	PB_DATA_TYPE.ENUM: null,
	PB_DATA_TYPE.FIXED32: null,
	PB_DATA_TYPE.SFIXED32: null,
	PB_DATA_TYPE.FLOAT: null,
	PB_DATA_TYPE.FIXED64: null,
	PB_DATA_TYPE.SFIXED64: null,
	PB_DATA_TYPE.DOUBLE: null,
	PB_DATA_TYPE.STRING: null,
	PB_DATA_TYPE.BYTES: null,
	PB_DATA_TYPE.MESSAGE: null,
	PB_DATA_TYPE.MAP: null
}

const DEFAULT_VALUES_3 = {
	PB_DATA_TYPE.INT32: 0,
	PB_DATA_TYPE.SINT32: 0,
	PB_DATA_TYPE.UINT32: 0,
	PB_DATA_TYPE.INT64: 0,
	PB_DATA_TYPE.SINT64: 0,
	PB_DATA_TYPE.UINT64: 0,
	PB_DATA_TYPE.BOOL: false,
	PB_DATA_TYPE.ENUM: 0,
	PB_DATA_TYPE.FIXED32: 0,
	PB_DATA_TYPE.SFIXED32: 0,
	PB_DATA_TYPE.FLOAT: 0.0,
	PB_DATA_TYPE.FIXED64: 0,
	PB_DATA_TYPE.SFIXED64: 0,
	PB_DATA_TYPE.DOUBLE: 0.0,
	PB_DATA_TYPE.STRING: "",
	PB_DATA_TYPE.BYTES: [],
	PB_DATA_TYPE.MESSAGE: null,
	PB_DATA_TYPE.MAP: []
}

enum PB_TYPE {
	VARINT = 0,
	FIX64 = 1,
	LENGTHDEL = 2,
	STARTGROUP = 3,
	ENDGROUP = 4,
	FIX32 = 5,
	UNDEFINED = 8
}

enum PB_RULE {
	OPTIONAL = 0,
	REQUIRED = 1,
	REPEATED = 2,
	RESERVED = 3
}

enum PB_SERVICE_STATE {
	FILLED = 0,
	UNFILLED = 1
}

class PBField:
	func _init(a_name : String, a_type : int, a_rule : int, a_tag : int, packed : bool, a_value = null):
		name = a_name
		type = a_type
		rule = a_rule
		tag = a_tag
		option_packed = packed
		value = a_value
		
	var name : String
	var type : int
	var rule : int
	var tag : int
	var option_packed : bool
	var value
	var is_map_field : bool = false
	var option_default : bool = false

class PBTypeTag:
	var ok : bool = false
	var type : int
	var tag : int
	var offset : int

class PBServiceField:
	var field : PBField
	var func_ref = null
	var state : int = PB_SERVICE_STATE.UNFILLED

class PBPacker:
	static func convert_signed(n : int) -> int:
		if n < -2147483648:
			return (n << 1) ^ (n >> 63)
		else:
			return (n << 1) ^ (n >> 31)

	static func deconvert_signed(n : int) -> int:
		if n & 0x01:
			return ~(n >> 1)
		else:
			return (n >> 1)

	static func pack_varint(value) -> PackedByteArray:
		var varint : PackedByteArray = PackedByteArray()
		if typeof(value) == TYPE_BOOL:
			if value:
				value = 1
			else:
				value = 0
		for _i in range(9):
			var b = value & 0x7F
			value >>= 7
			if value:
				varint.append(b | 0x80)
			else:
				varint.append(b)
				break
		if varint.size() == 9 && (varint[8] & 0x80 != 0):
			varint.append(0x01)
		return varint

	static func pack_bytes(value, count : int, data_type : int) -> PackedByteArray:
		var bytes : PackedByteArray = PackedByteArray()
		if data_type == PB_DATA_TYPE.FLOAT:
			var spb : StreamPeerBuffer = StreamPeerBuffer.new()
			spb.put_float(value)
			bytes = spb.get_data_array()
		elif data_type == PB_DATA_TYPE.DOUBLE:
			var spb : StreamPeerBuffer = StreamPeerBuffer.new()
			spb.put_double(value)
			bytes = spb.get_data_array()
		else:
			for _i in range(count):
				bytes.append(value & 0xFF)
				value >>= 8
		return bytes

	static func unpack_bytes(bytes : PackedByteArray, index : int, count : int, data_type : int):
		if data_type == PB_DATA_TYPE.FLOAT:
			return bytes.decode_float(index)
		elif data_type == PB_DATA_TYPE.DOUBLE:
			return bytes.decode_double(index)
		elif data_type == PB_DATA_TYPE.FIXED32:
			return bytes.decode_u32(index)
		elif data_type == PB_DATA_TYPE.SFIXED32:
			return bytes.decode_s32(index)
		elif data_type == PB_DATA_TYPE.FIXED64:
			return bytes.decode_u64(index)
		elif data_type == PB_DATA_TYPE.SFIXED64:
			return bytes.decode_s64(index)
		else:
			var value : int = 0
			for i in range(count):
				value |= bytes[index + i] << (8 * i)
			return value

	static func unpack_varint(varint_bytes) -> int:
		var value : int = 0
		var i: int = varint_bytes.size() - 1
		while i > -1:
			value = (value << 7) | (varint_bytes[i] & 0x7F)
			i -= 1
		return value

	static func pack_type_tag(type : int, tag : int) -> PackedByteArray:
		return pack_varint((tag << 3) | type)

	static func isolate_varint(bytes : PackedByteArray, index : int) -> PackedByteArray:
		var i: int = index
		while i <= index + 10 && i < bytes.size(): # Protobuf varint max size is 10 bytes
			if !(bytes[i] & 0x80):
				return bytes.slice(index, i + 1)
			i += 1
		return [] # Unreachable

	static func unpack_type_tag(bytes : PackedByteArray, index : int) -> PBTypeTag:
		var varint_bytes : PackedByteArray = isolate_varint(bytes, index)
		var result : PBTypeTag = PBTypeTag.new()
		if varint_bytes.size() != 0:
			result.ok = true
			result.offset = varint_bytes.size()
			var unpacked : int = unpack_varint(varint_bytes)
			result.type = unpacked & 0x07
			result.tag = unpacked >> 3
		return result

	static func pack_length_delimeted(type : int, tag : int, bytes : PackedByteArray) -> PackedByteArray:
		var result : PackedByteArray = pack_type_tag(type, tag)
		result.append_array(pack_varint(bytes.size()))
		result.append_array(bytes)
		return result

	static func pb_type_from_data_type(data_type : int) -> int:
		if data_type == PB_DATA_TYPE.INT32 || data_type == PB_DATA_TYPE.SINT32 || data_type == PB_DATA_TYPE.UINT32 || data_type == PB_DATA_TYPE.INT64 || data_type == PB_DATA_TYPE.SINT64 || data_type == PB_DATA_TYPE.UINT64 || data_type == PB_DATA_TYPE.BOOL || data_type == PB_DATA_TYPE.ENUM:
			return PB_TYPE.VARINT
		elif data_type == PB_DATA_TYPE.FIXED32 || data_type == PB_DATA_TYPE.SFIXED32 || data_type == PB_DATA_TYPE.FLOAT:
			return PB_TYPE.FIX32
		elif data_type == PB_DATA_TYPE.FIXED64 || data_type == PB_DATA_TYPE.SFIXED64 || data_type == PB_DATA_TYPE.DOUBLE:
			return PB_TYPE.FIX64
		elif data_type == PB_DATA_TYPE.STRING || data_type == PB_DATA_TYPE.BYTES || data_type == PB_DATA_TYPE.MESSAGE || data_type == PB_DATA_TYPE.MAP:
			return PB_TYPE.LENGTHDEL
		else:
			return PB_TYPE.UNDEFINED

	static func pack_field(field : PBField) -> PackedByteArray:
		var type : int = pb_type_from_data_type(field.type)
		var type_copy : int = type
		if field.rule == PB_RULE.REPEATED && field.option_packed:
			type = PB_TYPE.LENGTHDEL
		var head : PackedByteArray = pack_type_tag(type, field.tag)
		var data : PackedByteArray = PackedByteArray()
		if type == PB_TYPE.VARINT:
			var value
			if field.rule == PB_RULE.REPEATED:
				for v in field.value:
					data.append_array(head)
					if field.type == PB_DATA_TYPE.SINT32 || field.type == PB_DATA_TYPE.SINT64:
						value = convert_signed(v)
					else:
						value = v
					data.append_array(pack_varint(value))
				return data
			else:
				if field.type == PB_DATA_TYPE.SINT32 || field.type == PB_DATA_TYPE.SINT64:
					value = convert_signed(field.value)
				else:
					value = field.value
				data = pack_varint(value)
		elif type == PB_TYPE.FIX32:
			if field.rule == PB_RULE.REPEATED:
				for v in field.value:
					data.append_array(head)
					data.append_array(pack_bytes(v, 4, field.type))
				return data
			else:
				data.append_array(pack_bytes(field.value, 4, field.type))
		elif type == PB_TYPE.FIX64:
			if field.rule == PB_RULE.REPEATED:
				for v in field.value:
					data.append_array(head)
					data.append_array(pack_bytes(v, 8, field.type))
				return data
			else:
				data.append_array(pack_bytes(field.value, 8, field.type))
		elif type == PB_TYPE.LENGTHDEL:
			if field.rule == PB_RULE.REPEATED:
				if type_copy == PB_TYPE.VARINT:
					if field.type == PB_DATA_TYPE.SINT32 || field.type == PB_DATA_TYPE.SINT64:
						var signed_value : int
						for v in field.value:
							signed_value = convert_signed(v)
							data.append_array(pack_varint(signed_value))
					else:
						for v in field.value:
							data.append_array(pack_varint(v))
					return pack_length_delimeted(type, field.tag, data)
				elif type_copy == PB_TYPE.FIX32:
					for v in field.value:
						data.append_array(pack_bytes(v, 4, field.type))
					return pack_length_delimeted(type, field.tag, data)
				elif type_copy == PB_TYPE.FIX64:
					for v in field.value:
						data.append_array(pack_bytes(v, 8, field.type))
					return pack_length_delimeted(type, field.tag, data)
				elif field.type == PB_DATA_TYPE.STRING:
					for v in field.value:
						var obj = v.to_utf8_buffer()
						data.append_array(pack_length_delimeted(type, field.tag, obj))
					return data
				elif field.type == PB_DATA_TYPE.BYTES:
					for v in field.value:
						data.append_array(pack_length_delimeted(type, field.tag, v))
					return data
				elif typeof(field.value[0]) == TYPE_OBJECT:
					for v in field.value:
						var obj : PackedByteArray = v.to_bytes()
						data.append_array(pack_length_delimeted(type, field.tag, obj))
					return data
			else:
				if field.type == PB_DATA_TYPE.STRING:
					var str_bytes : PackedByteArray = field.value.to_utf8_buffer()
					if PROTO_VERSION == 2 || (PROTO_VERSION == 3 && str_bytes.size() > 0):
						data.append_array(str_bytes)
						return pack_length_delimeted(type, field.tag, data)
				if field.type == PB_DATA_TYPE.BYTES:
					if PROTO_VERSION == 2 || (PROTO_VERSION == 3 && field.value.size() > 0):
						data.append_array(field.value)
						return pack_length_delimeted(type, field.tag, data)
				elif typeof(field.value) == TYPE_OBJECT:
					var obj : PackedByteArray = field.value.to_bytes()
					if obj.size() > 0:
						data.append_array(obj)
					return pack_length_delimeted(type, field.tag, data)
				else:
					pass
		if data.size() > 0:
			head.append_array(data)
			return head
		else:
			return data

	static func skip_unknown_field(bytes : PackedByteArray, offset : int, type : int) -> int:
		if type == PB_TYPE.VARINT:
			return offset + isolate_varint(bytes, offset).size()
		if type == PB_TYPE.FIX64:
			return offset + 8
		if type == PB_TYPE.LENGTHDEL:
			var length_bytes : PackedByteArray = isolate_varint(bytes, offset)
			var length : int = unpack_varint(length_bytes)
			return offset + length_bytes.size() + length
		if type == PB_TYPE.FIX32:
			return offset + 4
		return PB_ERR.UNDEFINED_STATE

	static func unpack_field(bytes : PackedByteArray, offset : int, field : PBField, type : int, message_func_ref) -> int:
		if field.rule == PB_RULE.REPEATED && type != PB_TYPE.LENGTHDEL && field.option_packed:
			var count = isolate_varint(bytes, offset)
			if count.size() > 0:
				offset += count.size()
				count = unpack_varint(count)
				if type == PB_TYPE.VARINT:
					var val
					var counter = offset + count
					while offset < counter:
						val = isolate_varint(bytes, offset)
						if val.size() > 0:
							offset += val.size()
							val = unpack_varint(val)
							if field.type == PB_DATA_TYPE.SINT32 || field.type == PB_DATA_TYPE.SINT64:
								val = deconvert_signed(val)
							elif field.type == PB_DATA_TYPE.BOOL:
								if val:
									val = true
								else:
									val = false
							field.value.append(val)
						else:
							return PB_ERR.REPEATED_COUNT_MISMATCH
					return offset
				elif type == PB_TYPE.FIX32 || type == PB_TYPE.FIX64:
					var type_size
					if type == PB_TYPE.FIX32:
						type_size = 4
					else:
						type_size = 8
					var val
					var counter = offset + count
					while offset < counter:
						if (offset + type_size) > bytes.size():
							return PB_ERR.REPEATED_COUNT_MISMATCH
						val = unpack_bytes(bytes, offset, type_size, field.type)
						offset += type_size
						field.value.append(val)
					return offset
			else:
				return PB_ERR.REPEATED_COUNT_NOT_FOUND
		else:
			if type == PB_TYPE.VARINT:
				var val = isolate_varint(bytes, offset)
				if val.size() > 0:
					offset += val.size()
					val = unpack_varint(val)
					if field.type == PB_DATA_TYPE.SINT32 || field.type == PB_DATA_TYPE.SINT64:
						val = deconvert_signed(val)
					elif field.type == PB_DATA_TYPE.BOOL:
						if val:
							val = true
						else:
							val = false
					if field.rule == PB_RULE.REPEATED:
						field.value.append(val)
					else:
						field.value = val
				else:
					return PB_ERR.VARINT_NOT_FOUND
				return offset
			elif type == PB_TYPE.FIX32 || type == PB_TYPE.FIX64:
				var type_size
				if type == PB_TYPE.FIX32:
					type_size = 4
				else:
					type_size = 8
				var val
				if (offset + type_size) > bytes.size():
					return PB_ERR.REPEATED_COUNT_MISMATCH
				val = unpack_bytes(bytes, offset, type_size, field.type)
				offset += type_size
				if field.rule == PB_RULE.REPEATED:
					field.value.append(val)
				else:
					field.value = val
				return offset
			elif type == PB_TYPE.LENGTHDEL:
				var inner_size = isolate_varint(bytes, offset)
				if inner_size.size() > 0:
					offset += inner_size.size()
					inner_size = unpack_varint(inner_size)
					if inner_size >= 0:
						if inner_size + offset > bytes.size():
							return PB_ERR.LENGTHDEL_SIZE_MISMATCH
						if message_func_ref != null:
							var message = message_func_ref.call()
							if inner_size > 0:
								var sub_offset = message.from_bytes(bytes, offset, inner_size + offset)
								if sub_offset > 0:
									if sub_offset - offset >= inner_size:
										offset = sub_offset
										return offset
									else:
										return PB_ERR.LENGTHDEL_SIZE_MISMATCH
								return sub_offset
							else:
								return offset
						elif field.type == PB_DATA_TYPE.STRING:
							var str_bytes : PackedByteArray = bytes.slice(offset, inner_size + offset)
							if field.rule == PB_RULE.REPEATED:
								field.value.append(str_bytes.get_string_from_utf8())
							else:
								field.value = str_bytes.get_string_from_utf8()
							return offset + inner_size
						elif field.type == PB_DATA_TYPE.BYTES:
							var val_bytes : PackedByteArray = bytes.slice(offset, inner_size + offset)
							if field.rule == PB_RULE.REPEATED:
								field.value.append(val_bytes)
							else:
								field.value = val_bytes
							return offset + inner_size
					else:
						return PB_ERR.LENGTHDEL_SIZE_NOT_FOUND
				else:
					return PB_ERR.LENGTHDEL_SIZE_NOT_FOUND
		return PB_ERR.UNDEFINED_STATE

	static func unpack_message(data, bytes : PackedByteArray, offset : int, limit : int) -> int:
		while true:
			var tt : PBTypeTag = unpack_type_tag(bytes, offset)
			if tt.ok:
				offset += tt.offset
				if data.has(tt.tag):
					var service : PBServiceField = data[tt.tag]
					var type : int = pb_type_from_data_type(service.field.type)
					if type == tt.type || (tt.type == PB_TYPE.LENGTHDEL && service.field.rule == PB_RULE.REPEATED && service.field.option_packed):
						var res : int = unpack_field(bytes, offset, service.field, type, service.func_ref)
						if res > 0:
							service.state = PB_SERVICE_STATE.FILLED
							offset = res
							if offset == limit:
								return offset
							elif offset > limit:
								return PB_ERR.PACKAGE_SIZE_MISMATCH
						elif res < 0:
							return res
						else:
							break
				else:
					var res : int = skip_unknown_field(bytes, offset, tt.type)
					if res > 0:
						offset = res
						if offset == limit:
							return offset
						elif offset > limit:
							return PB_ERR.PACKAGE_SIZE_MISMATCH
					elif res < 0:
						return res
					else:
						break							
			else:
				return offset
		return PB_ERR.UNDEFINED_STATE

	static func pack_message(data) -> PackedByteArray:
		var DEFAULT_VALUES
		if PROTO_VERSION == 2:
			DEFAULT_VALUES = DEFAULT_VALUES_2
		elif PROTO_VERSION == 3:
			DEFAULT_VALUES = DEFAULT_VALUES_3
		var result : PackedByteArray = PackedByteArray()
		var keys : Array = data.keys()
		keys.sort()
		for i in keys:
			if data[i].field.value != null:
				if data[i].state == PB_SERVICE_STATE.UNFILLED \
				&& !data[i].field.is_map_field \
				&& typeof(data[i].field.value) == typeof(DEFAULT_VALUES[data[i].field.type]) \
				&& data[i].field.value == DEFAULT_VALUES[data[i].field.type]:
					continue
				elif data[i].field.rule == PB_RULE.REPEATED && data[i].field.value.size() == 0:
					continue
				result.append_array(pack_field(data[i].field))
			elif data[i].field.rule == PB_RULE.REQUIRED:
				print("Error: required field is not filled: Tag:", data[i].field.tag)
				return PackedByteArray()
		return result

	static func check_required(data) -> bool:
		var keys : Array = data.keys()
		for i in keys:
			if data[i].field.rule == PB_RULE.REQUIRED && data[i].state == PB_SERVICE_STATE.UNFILLED:
				return false
		return true

	static func construct_map(key_values):
		var result = {}
		for kv in key_values:
			result[kv.get_key()] = kv.get_value()
		return result
	
	static func tabulate(text : String, nesting : int) -> String:
		var tab : String = ""
		for _i in range(nesting):
			tab += DEBUG_TAB
		return tab + text
	
	static func value_to_string(value, field : PBField, nesting : int) -> String:
		var result : String = ""
		var text : String
		if field.type == PB_DATA_TYPE.MESSAGE:
			result += "{"
			nesting += 1
			text = message_to_string(value.data, nesting)
			if text != "":
				result += "\n" + text
				nesting -= 1
				result += tabulate("}", nesting)
			else:
				nesting -= 1
				result += "}"
		elif field.type == PB_DATA_TYPE.BYTES:
			result += "<"
			for i in range(value.size()):
				result += str(value[i])
				if i != (value.size() - 1):
					result += ", "
			result += ">"
		elif field.type == PB_DATA_TYPE.STRING:
			result += "\"" + value + "\""
		elif field.type == PB_DATA_TYPE.ENUM:
			result += "ENUM::" + str(value)
		else:
			result += str(value)
		return result
	
	static func field_to_string(field : PBField, nesting : int) -> String:
		var result : String = tabulate(field.name + ": ", nesting)
		if field.type == PB_DATA_TYPE.MAP:
			if field.value.size() > 0:
				result += "(\n"
				nesting += 1
				for i in range(field.value.size()):
					var local_key_value = field.value[i].data[1].field
					result += tabulate(value_to_string(local_key_value.value, local_key_value, nesting), nesting) + ": "
					local_key_value = field.value[i].data[2].field
					result += value_to_string(local_key_value.value, local_key_value, nesting)
					if i != (field.value.size() - 1):
						result += ","
					result += "\n"
				nesting -= 1
				result += tabulate(")", nesting)
			else:
				result += "()"
		elif field.rule == PB_RULE.REPEATED:
			if field.value.size() > 0:
				result += "[\n"
				nesting += 1
				for i in range(field.value.size()):
					result += tabulate(str(i) + ": ", nesting)
					result += value_to_string(field.value[i], field, nesting)
					if i != (field.value.size() - 1):
						result += ","
					result += "\n"
				nesting -= 1
				result += tabulate("]", nesting)
			else:
				result += "[]"
		else:
			result += value_to_string(field.value, field, nesting)
		result += ";\n"
		return result
		
	static func message_to_string(data, nesting : int = 0) -> String:
		var DEFAULT_VALUES
		if PROTO_VERSION == 2:
			DEFAULT_VALUES = DEFAULT_VALUES_2
		elif PROTO_VERSION == 3:
			DEFAULT_VALUES = DEFAULT_VALUES_3
		var result : String = ""
		var keys : Array = data.keys()
		keys.sort()
		for i in keys:
			if data[i].field.value != null:
				if data[i].state == PB_SERVICE_STATE.UNFILLED \
				&& !data[i].field.is_map_field \
				&& typeof(data[i].field.value) == typeof(DEFAULT_VALUES[data[i].field.type]) \
				&& data[i].field.value == DEFAULT_VALUES[data[i].field.type]:
					continue
				elif data[i].field.rule == PB_RULE.REPEATED && data[i].field.value.size() == 0:
					continue
				result += field_to_string(data[i].field, nesting)
			elif data[i].field.rule == PB_RULE.REQUIRED:
				result += data[i].field.name + ": " + "error"
		return result



############### USER DATA BEGIN ################


enum ProtoTunnelID {
	PROTO_TUNNEL_WORKER_MIN = 0,
	PROTO_TUNNEL_ID_OTHER = -1,
	PROTO_TUNNEL_ID_MAIN = -2
}

class ProtoTunnelPackage:
	func _init():
		var service
		
		__sourceTunnelsID = PBField.new("sourceTunnelsID", PB_DATA_TYPE.INT32, PB_RULE.OPTIONAL, 1, true, DEFAULT_VALUES_3[PB_DATA_TYPE.INT32])
		service = PBServiceField.new()
		service.field = __sourceTunnelsID
		data[__sourceTunnelsID.tag] = service
		
		var __targetTunnelsID_default: Array[int] = []
		__targetTunnelsID = PBField.new("targetTunnelsID", PB_DATA_TYPE.INT32, PB_RULE.REPEATED, 2, true, __targetTunnelsID_default)
		service = PBServiceField.new()
		service.field = __targetTunnelsID
		data[__targetTunnelsID.tag] = service
		
		__targetAllWorker = PBField.new("targetAllWorker", PB_DATA_TYPE.BOOL, PB_RULE.OPTIONAL, 3, true, DEFAULT_VALUES_3[PB_DATA_TYPE.BOOL])
		service = PBServiceField.new()
		service.field = __targetAllWorker
		data[__targetAllWorker.tag] = service
		
		__innerProtoPackage = PBField.new("innerProtoPackage", PB_DATA_TYPE.MESSAGE, PB_RULE.OPTIONAL, 5, true, DEFAULT_VALUES_3[PB_DATA_TYPE.MESSAGE])
		service = PBServiceField.new()
		service.field = __innerProtoPackage
		service.func_ref = Callable(self, "new_innerProtoPackage")
		data[__innerProtoPackage.tag] = service
		
	var data = {}
	
	var __sourceTunnelsID: PBField
	func has_sourceTunnelsID() -> bool:
		if __sourceTunnelsID.value != null:
			return true
		return false
	func get_sourceTunnelsID() -> int:
		return __sourceTunnelsID.value
	func clear_sourceTunnelsID() -> void:
		data[1].state = PB_SERVICE_STATE.UNFILLED
		__sourceTunnelsID.value = DEFAULT_VALUES_3[PB_DATA_TYPE.INT32]
	func set_sourceTunnelsID(value : int) -> void:
		__sourceTunnelsID.value = value
	
	var __targetTunnelsID: PBField
	func get_targetTunnelsID() -> Array[int]:
		return __targetTunnelsID.value
	func clear_targetTunnelsID() -> void:
		data[2].state = PB_SERVICE_STATE.UNFILLED
		__targetTunnelsID.value.clear()
	func add_targetTunnelsID(value : int) -> void:
		__targetTunnelsID.value.append(value)
	
	var __targetAllWorker: PBField
	func has_targetAllWorker() -> bool:
		if __targetAllWorker.value != null:
			return true
		return false
	func get_targetAllWorker() -> bool:
		return __targetAllWorker.value
	func clear_targetAllWorker() -> void:
		data[3].state = PB_SERVICE_STATE.UNFILLED
		__targetAllWorker.value = DEFAULT_VALUES_3[PB_DATA_TYPE.BOOL]
	func set_targetAllWorker(value : bool) -> void:
		__targetAllWorker.value = value
	
	var __innerProtoPackage: PBField
	func has_innerProtoPackage() -> bool:
		if __innerProtoPackage.value != null:
			return true
		return false
	func get_innerProtoPackage() -> ProtoPackage:
		return __innerProtoPackage.value
	func clear_innerProtoPackage() -> void:
		data[5].state = PB_SERVICE_STATE.UNFILLED
		__innerProtoPackage.value = DEFAULT_VALUES_3[PB_DATA_TYPE.MESSAGE]
	func new_innerProtoPackage() -> ProtoPackage:
		__innerProtoPackage.value = ProtoPackage.new()
		return __innerProtoPackage.value
	
	func _to_string() -> String:
		return PBPacker.message_to_string(data)
		
	func to_bytes() -> PackedByteArray:
		return PBPacker.pack_message(data)
		
	func from_bytes(bytes : PackedByteArray, offset : int = 0, limit : int = -1) -> int:
		var cur_limit = bytes.size()
		if limit != -1:
			cur_limit = limit
		var result = PBPacker.unpack_message(data, bytes, offset, cur_limit)
		if result == cur_limit:
			if PBPacker.check_required(data):
				if limit == -1:
					return PB_ERR.NO_ERRORS
			else:
				return PB_ERR.REQUIRED_FIELDS
		elif limit == -1 && result > 0:
			return PB_ERR.PARSE_INCOMPLETE
		return result
	
class ProtoTunnelClientForwardMessage:
	func _init():
		var service
		
		__sourceGid = PBField.new("sourceGid", PB_DATA_TYPE.UINT64, PB_RULE.OPTIONAL, 1, true, DEFAULT_VALUES_3[PB_DATA_TYPE.UINT64])
		service = PBServiceField.new()
		service.field = __sourceGid
		data[__sourceGid.tag] = service
		
		var __targetGid_default: Array[int] = []
		__targetGid = PBField.new("targetGid", PB_DATA_TYPE.UINT64, PB_RULE.REPEATED, 2, true, __targetGid_default)
		service = PBServiceField.new()
		service.field = __targetGid
		data[__targetGid.tag] = service
		
		__innerProtoPackage = PBField.new("innerProtoPackage", PB_DATA_TYPE.MESSAGE, PB_RULE.OPTIONAL, 3, true, DEFAULT_VALUES_3[PB_DATA_TYPE.MESSAGE])
		service = PBServiceField.new()
		service.field = __innerProtoPackage
		service.func_ref = Callable(self, "new_innerProtoPackage")
		data[__innerProtoPackage.tag] = service
		
	var data = {}
	
	var __sourceGid: PBField
	func has_sourceGid() -> bool:
		if __sourceGid.value != null:
			return true
		return false
	func get_sourceGid() -> int:
		return __sourceGid.value
	func clear_sourceGid() -> void:
		data[1].state = PB_SERVICE_STATE.UNFILLED
		__sourceGid.value = DEFAULT_VALUES_3[PB_DATA_TYPE.UINT64]
	func set_sourceGid(value : int) -> void:
		__sourceGid.value = value
	
	var __targetGid: PBField
	func get_targetGid() -> Array[int]:
		return __targetGid.value
	func clear_targetGid() -> void:
		data[2].state = PB_SERVICE_STATE.UNFILLED
		__targetGid.value.clear()
	func add_targetGid(value : int) -> void:
		__targetGid.value.append(value)
	
	var __innerProtoPackage: PBField
	func has_innerProtoPackage() -> bool:
		if __innerProtoPackage.value != null:
			return true
		return false
	func get_innerProtoPackage() -> ProtoPackage:
		return __innerProtoPackage.value
	func clear_innerProtoPackage() -> void:
		data[3].state = PB_SERVICE_STATE.UNFILLED
		__innerProtoPackage.value = DEFAULT_VALUES_3[PB_DATA_TYPE.MESSAGE]
	func new_innerProtoPackage() -> ProtoPackage:
		__innerProtoPackage.value = ProtoPackage.new()
		return __innerProtoPackage.value
	
	func _to_string() -> String:
		return PBPacker.message_to_string(data)
		
	func to_bytes() -> PackedByteArray:
		return PBPacker.pack_message(data)
		
	func from_bytes(bytes : PackedByteArray, offset : int = 0, limit : int = -1) -> int:
		var cur_limit = bytes.size()
		if limit != -1:
			cur_limit = limit
		var result = PBPacker.unpack_message(data, bytes, offset, cur_limit)
		if result == cur_limit:
			if PBPacker.check_required(data):
				if limit == -1:
					return PB_ERR.NO_ERRORS
			else:
				return PB_ERR.REQUIRED_FIELDS
		elif limit == -1 && result > 0:
			return PB_ERR.PARSE_INCOMPLETE
		return result
	
class ProtoTunnelMain2WorkerNewClient:
	func _init():
		var service
		
		__fd = PBField.new("fd", PB_DATA_TYPE.INT32, PB_RULE.OPTIONAL, 1, true, DEFAULT_VALUES_3[PB_DATA_TYPE.INT32])
		service = PBServiceField.new()
		service.field = __fd
		data[__fd.tag] = service
		
		__gid = PBField.new("gid", PB_DATA_TYPE.UINT64, PB_RULE.OPTIONAL, 2, true, DEFAULT_VALUES_3[PB_DATA_TYPE.UINT64])
		service = PBServiceField.new()
		service.field = __gid
		data[__gid.tag] = service
		
	var data = {}
	
	var __fd: PBField
	func has_fd() -> bool:
		if __fd.value != null:
			return true
		return false
	func get_fd() -> int:
		return __fd.value
	func clear_fd() -> void:
		data[1].state = PB_SERVICE_STATE.UNFILLED
		__fd.value = DEFAULT_VALUES_3[PB_DATA_TYPE.INT32]
	func set_fd(value : int) -> void:
		__fd.value = value
	
	var __gid: PBField
	func has_gid() -> bool:
		if __gid.value != null:
			return true
		return false
	func get_gid() -> int:
		return __gid.value
	func clear_gid() -> void:
		data[2].state = PB_SERVICE_STATE.UNFILLED
		__gid.value = DEFAULT_VALUES_3[PB_DATA_TYPE.UINT64]
	func set_gid(value : int) -> void:
		__gid.value = value
	
	func _to_string() -> String:
		return PBPacker.message_to_string(data)
		
	func to_bytes() -> PackedByteArray:
		return PBPacker.pack_message(data)
		
	func from_bytes(bytes : PackedByteArray, offset : int = 0, limit : int = -1) -> int:
		var cur_limit = bytes.size()
		if limit != -1:
			cur_limit = limit
		var result = PBPacker.unpack_message(data, bytes, offset, cur_limit)
		if result == cur_limit:
			if PBPacker.check_required(data):
				if limit == -1:
					return PB_ERR.NO_ERRORS
			else:
				return PB_ERR.REQUIRED_FIELDS
		elif limit == -1 && result > 0:
			return PB_ERR.PARSE_INCOMPLETE
		return result
	
class ProtoTunnelWebsocketBroadcast:
	func _init():
		var service
		
		__data = PBField.new("data", PB_DATA_TYPE.BYTES, PB_RULE.OPTIONAL, 1, true, DEFAULT_VALUES_3[PB_DATA_TYPE.BYTES])
		service = PBServiceField.new()
		service.field = __data
		data[__data.tag] = service
		
	var data = {}
	
	var __data: PBField
	func has_data() -> bool:
		if __data.value != null:
			return true
		return false
	func get_data() -> PackedByteArray:
		return __data.value
	func clear_data() -> void:
		data[1].state = PB_SERVICE_STATE.UNFILLED
		__data.value = DEFAULT_VALUES_3[PB_DATA_TYPE.BYTES]
	func set_data(value : PackedByteArray) -> void:
		__data.value = value
	
	func _to_string() -> String:
		return PBPacker.message_to_string(data)
		
	func to_bytes() -> PackedByteArray:
		return PBPacker.pack_message(data)
		
	func from_bytes(bytes : PackedByteArray, offset : int = 0, limit : int = -1) -> int:
		var cur_limit = bytes.size()
		if limit != -1:
			cur_limit = limit
		var result = PBPacker.unpack_message(data, bytes, offset, cur_limit)
		if result == cur_limit:
			if PBPacker.check_required(data):
				if limit == -1:
					return PB_ERR.NO_ERRORS
			else:
				return PB_ERR.REQUIRED_FIELDS
		elif limit == -1 && result > 0:
			return PB_ERR.PARSE_INCOMPLETE
		return result
	
class ProtoTunnelWorker2OtherEventNewClientConnection:
	func _init():
		var service
		
		__gid = PBField.new("gid", PB_DATA_TYPE.UINT64, PB_RULE.OPTIONAL, 1, true, DEFAULT_VALUES_3[PB_DATA_TYPE.UINT64])
		service = PBServiceField.new()
		service.field = __gid
		data[__gid.tag] = service
		
		__ip = PBField.new("ip", PB_DATA_TYPE.STRING, PB_RULE.OPTIONAL, 2, true, DEFAULT_VALUES_3[PB_DATA_TYPE.STRING])
		service = PBServiceField.new()
		service.field = __ip
		data[__ip.tag] = service
		
		__port = PBField.new("port", PB_DATA_TYPE.INT32, PB_RULE.OPTIONAL, 3, true, DEFAULT_VALUES_3[PB_DATA_TYPE.INT32])
		service = PBServiceField.new()
		service.field = __port
		data[__port.tag] = service
		
	var data = {}
	
	var __gid: PBField
	func has_gid() -> bool:
		if __gid.value != null:
			return true
		return false
	func get_gid() -> int:
		return __gid.value
	func clear_gid() -> void:
		data[1].state = PB_SERVICE_STATE.UNFILLED
		__gid.value = DEFAULT_VALUES_3[PB_DATA_TYPE.UINT64]
	func set_gid(value : int) -> void:
		__gid.value = value
	
	var __ip: PBField
	func has_ip() -> bool:
		if __ip.value != null:
			return true
		return false
	func get_ip() -> String:
		return __ip.value
	func clear_ip() -> void:
		data[2].state = PB_SERVICE_STATE.UNFILLED
		__ip.value = DEFAULT_VALUES_3[PB_DATA_TYPE.STRING]
	func set_ip(value : String) -> void:
		__ip.value = value
	
	var __port: PBField
	func has_port() -> bool:
		if __port.value != null:
			return true
		return false
	func get_port() -> int:
		return __port.value
	func clear_port() -> void:
		data[3].state = PB_SERVICE_STATE.UNFILLED
		__port.value = DEFAULT_VALUES_3[PB_DATA_TYPE.INT32]
	func set_port(value : int) -> void:
		__port.value = value
	
	func _to_string() -> String:
		return PBPacker.message_to_string(data)
		
	func to_bytes() -> PackedByteArray:
		return PBPacker.pack_message(data)
		
	func from_bytes(bytes : PackedByteArray, offset : int = 0, limit : int = -1) -> int:
		var cur_limit = bytes.size()
		if limit != -1:
			cur_limit = limit
		var result = PBPacker.unpack_message(data, bytes, offset, cur_limit)
		if result == cur_limit:
			if PBPacker.check_required(data):
				if limit == -1:
					return PB_ERR.NO_ERRORS
			else:
				return PB_ERR.REQUIRED_FIELDS
		elif limit == -1 && result > 0:
			return PB_ERR.PARSE_INCOMPLETE
		return result
	
class ProtoTunnelOther2WorkerTest:
	func _init():
		var service
		
		__time = PBField.new("time", PB_DATA_TYPE.UINT64, PB_RULE.OPTIONAL, 1, true, DEFAULT_VALUES_3[PB_DATA_TYPE.UINT64])
		service = PBServiceField.new()
		service.field = __time
		data[__time.tag] = service
		
	var data = {}
	
	var __time: PBField
	func has_time() -> bool:
		if __time.value != null:
			return true
		return false
	func get_time() -> int:
		return __time.value
	func clear_time() -> void:
		data[1].state = PB_SERVICE_STATE.UNFILLED
		__time.value = DEFAULT_VALUES_3[PB_DATA_TYPE.UINT64]
	func set_time(value : int) -> void:
		__time.value = value
	
	func _to_string() -> String:
		return PBPacker.message_to_string(data)
		
	func to_bytes() -> PackedByteArray:
		return PBPacker.pack_message(data)
		
	func from_bytes(bytes : PackedByteArray, offset : int = 0, limit : int = -1) -> int:
		var cur_limit = bytes.size()
		if limit != -1:
			cur_limit = limit
		var result = PBPacker.unpack_message(data, bytes, offset, cur_limit)
		if result == cur_limit:
			if PBPacker.check_required(data):
				if limit == -1:
					return PB_ERR.NO_ERRORS
			else:
				return PB_ERR.REQUIRED_FIELDS
		elif limit == -1 && result > 0:
			return PB_ERR.PARSE_INCOMPLETE
		return result
	
class ProtoTunnelWorker2OtherLuaVM:
	func _init():
		var service
		
		__gid = PBField.new("gid", PB_DATA_TYPE.UINT64, PB_RULE.OPTIONAL, 1, true, DEFAULT_VALUES_3[PB_DATA_TYPE.UINT64])
		service = PBServiceField.new()
		service.field = __gid
		data[__gid.tag] = service
		
		__workerIdx = PBField.new("workerIdx", PB_DATA_TYPE.INT32, PB_RULE.OPTIONAL, 2, true, DEFAULT_VALUES_3[PB_DATA_TYPE.INT32])
		service = PBServiceField.new()
		service.field = __workerIdx
		data[__workerIdx.tag] = service
		
		__innerProtoPackage = PBField.new("innerProtoPackage", PB_DATA_TYPE.MESSAGE, PB_RULE.OPTIONAL, 3, true, DEFAULT_VALUES_3[PB_DATA_TYPE.MESSAGE])
		service = PBServiceField.new()
		service.field = __innerProtoPackage
		service.func_ref = Callable(self, "new_innerProtoPackage")
		data[__innerProtoPackage.tag] = service
		
	var data = {}
	
	var __gid: PBField
	func has_gid() -> bool:
		if __gid.value != null:
			return true
		return false
	func get_gid() -> int:
		return __gid.value
	func clear_gid() -> void:
		data[1].state = PB_SERVICE_STATE.UNFILLED
		__gid.value = DEFAULT_VALUES_3[PB_DATA_TYPE.UINT64]
	func set_gid(value : int) -> void:
		__gid.value = value
	
	var __workerIdx: PBField
	func has_workerIdx() -> bool:
		if __workerIdx.value != null:
			return true
		return false
	func get_workerIdx() -> int:
		return __workerIdx.value
	func clear_workerIdx() -> void:
		data[2].state = PB_SERVICE_STATE.UNFILLED
		__workerIdx.value = DEFAULT_VALUES_3[PB_DATA_TYPE.INT32]
	func set_workerIdx(value : int) -> void:
		__workerIdx.value = value
	
	var __innerProtoPackage: PBField
	func has_innerProtoPackage() -> bool:
		if __innerProtoPackage.value != null:
			return true
		return false
	func get_innerProtoPackage() -> ProtoPackage:
		return __innerProtoPackage.value
	func clear_innerProtoPackage() -> void:
		data[3].state = PB_SERVICE_STATE.UNFILLED
		__innerProtoPackage.value = DEFAULT_VALUES_3[PB_DATA_TYPE.MESSAGE]
	func new_innerProtoPackage() -> ProtoPackage:
		__innerProtoPackage.value = ProtoPackage.new()
		return __innerProtoPackage.value
	
	func _to_string() -> String:
		return PBPacker.message_to_string(data)
		
	func to_bytes() -> PackedByteArray:
		return PBPacker.pack_message(data)
		
	func from_bytes(bytes : PackedByteArray, offset : int = 0, limit : int = -1) -> int:
		var cur_limit = bytes.size()
		if limit != -1:
			cur_limit = limit
		var result = PBPacker.unpack_message(data, bytes, offset, cur_limit)
		if result == cur_limit:
			if PBPacker.check_required(data):
				if limit == -1:
					return PB_ERR.NO_ERRORS
			else:
				return PB_ERR.REQUIRED_FIELDS
		elif limit == -1 && result > 0:
			return PB_ERR.PARSE_INCOMPLETE
		return result
	
class ProtoTunnelOtherLuaVM2WorkerConn:
	func _init():
		var service
		
		__gid = PBField.new("gid", PB_DATA_TYPE.UINT64, PB_RULE.OPTIONAL, 1, true, DEFAULT_VALUES_3[PB_DATA_TYPE.UINT64])
		service = PBServiceField.new()
		service.field = __gid
		data[__gid.tag] = service
		
		__workerIdx = PBField.new("workerIdx", PB_DATA_TYPE.INT32, PB_RULE.OPTIONAL, 2, true, DEFAULT_VALUES_3[PB_DATA_TYPE.INT32])
		service = PBServiceField.new()
		service.field = __workerIdx
		data[__workerIdx.tag] = service
		
		__innerProtoPackage = PBField.new("innerProtoPackage", PB_DATA_TYPE.MESSAGE, PB_RULE.OPTIONAL, 3, true, DEFAULT_VALUES_3[PB_DATA_TYPE.MESSAGE])
		service = PBServiceField.new()
		service.field = __innerProtoPackage
		service.func_ref = Callable(self, "new_innerProtoPackage")
		data[__innerProtoPackage.tag] = service
		
	var data = {}
	
	var __gid: PBField
	func has_gid() -> bool:
		if __gid.value != null:
			return true
		return false
	func get_gid() -> int:
		return __gid.value
	func clear_gid() -> void:
		data[1].state = PB_SERVICE_STATE.UNFILLED
		__gid.value = DEFAULT_VALUES_3[PB_DATA_TYPE.UINT64]
	func set_gid(value : int) -> void:
		__gid.value = value
	
	var __workerIdx: PBField
	func has_workerIdx() -> bool:
		if __workerIdx.value != null:
			return true
		return false
	func get_workerIdx() -> int:
		return __workerIdx.value
	func clear_workerIdx() -> void:
		data[2].state = PB_SERVICE_STATE.UNFILLED
		__workerIdx.value = DEFAULT_VALUES_3[PB_DATA_TYPE.INT32]
	func set_workerIdx(value : int) -> void:
		__workerIdx.value = value
	
	var __innerProtoPackage: PBField
	func has_innerProtoPackage() -> bool:
		if __innerProtoPackage.value != null:
			return true
		return false
	func get_innerProtoPackage() -> ProtoPackage:
		return __innerProtoPackage.value
	func clear_innerProtoPackage() -> void:
		data[3].state = PB_SERVICE_STATE.UNFILLED
		__innerProtoPackage.value = DEFAULT_VALUES_3[PB_DATA_TYPE.MESSAGE]
	func new_innerProtoPackage() -> ProtoPackage:
		__innerProtoPackage.value = ProtoPackage.new()
		return __innerProtoPackage.value
	
	func _to_string() -> String:
		return PBPacker.message_to_string(data)
		
	func to_bytes() -> PackedByteArray:
		return PBPacker.pack_message(data)
		
	func from_bytes(bytes : PackedByteArray, offset : int = 0, limit : int = -1) -> int:
		var cur_limit = bytes.size()
		if limit != -1:
			cur_limit = limit
		var result = PBPacker.unpack_message(data, bytes, offset, cur_limit)
		if result == cur_limit:
			if PBPacker.check_required(data):
				if limit == -1:
					return PB_ERR.NO_ERRORS
			else:
				return PB_ERR.REQUIRED_FIELDS
		elif limit == -1 && result > 0:
			return PB_ERR.PARSE_INCOMPLETE
		return result
	
class ProtoTunnelWorker2OtherEventCloseClientConnection:
	func _init():
		var service
		
		__gid = PBField.new("gid", PB_DATA_TYPE.UINT64, PB_RULE.OPTIONAL, 1, true, DEFAULT_VALUES_3[PB_DATA_TYPE.UINT64])
		service = PBServiceField.new()
		service.field = __gid
		data[__gid.tag] = service
		
	var data = {}
	
	var __gid: PBField
	func has_gid() -> bool:
		if __gid.value != null:
			return true
		return false
	func get_gid() -> int:
		return __gid.value
	func clear_gid() -> void:
		data[1].state = PB_SERVICE_STATE.UNFILLED
		__gid.value = DEFAULT_VALUES_3[PB_DATA_TYPE.UINT64]
	func set_gid(value : int) -> void:
		__gid.value = value
	
	func _to_string() -> String:
		return PBPacker.message_to_string(data)
		
	func to_bytes() -> PackedByteArray:
		return PBPacker.pack_message(data)
		
	func from_bytes(bytes : PackedByteArray, offset : int = 0, limit : int = -1) -> int:
		var cur_limit = bytes.size()
		if limit != -1:
			cur_limit = limit
		var result = PBPacker.unpack_message(data, bytes, offset, cur_limit)
		if result == cur_limit:
			if PBPacker.check_required(data):
				if limit == -1:
					return PB_ERR.NO_ERRORS
			else:
				return PB_ERR.REQUIRED_FIELDS
		elif limit == -1 && result > 0:
			return PB_ERR.PARSE_INCOMPLETE
		return result
	
class ProtoTunnelOtherLuaVM2WorkerCloseClientConnection:
	func _init():
		var service
		
		__gid = PBField.new("gid", PB_DATA_TYPE.UINT64, PB_RULE.OPTIONAL, 1, true, DEFAULT_VALUES_3[PB_DATA_TYPE.UINT64])
		service = PBServiceField.new()
		service.field = __gid
		data[__gid.tag] = service
		
		__workerIdx = PBField.new("workerIdx", PB_DATA_TYPE.INT32, PB_RULE.OPTIONAL, 2, true, DEFAULT_VALUES_3[PB_DATA_TYPE.INT32])
		service = PBServiceField.new()
		service.field = __workerIdx
		data[__workerIdx.tag] = service
		
	var data = {}
	
	var __gid: PBField
	func has_gid() -> bool:
		if __gid.value != null:
			return true
		return false
	func get_gid() -> int:
		return __gid.value
	func clear_gid() -> void:
		data[1].state = PB_SERVICE_STATE.UNFILLED
		__gid.value = DEFAULT_VALUES_3[PB_DATA_TYPE.UINT64]
	func set_gid(value : int) -> void:
		__gid.value = value
	
	var __workerIdx: PBField
	func has_workerIdx() -> bool:
		if __workerIdx.value != null:
			return true
		return false
	func get_workerIdx() -> int:
		return __workerIdx.value
	func clear_workerIdx() -> void:
		data[2].state = PB_SERVICE_STATE.UNFILLED
		__workerIdx.value = DEFAULT_VALUES_3[PB_DATA_TYPE.INT32]
	func set_workerIdx(value : int) -> void:
		__workerIdx.value = value
	
	func _to_string() -> String:
		return PBPacker.message_to_string(data)
		
	func to_bytes() -> PackedByteArray:
		return PBPacker.pack_message(data)
		
	func from_bytes(bytes : PackedByteArray, offset : int = 0, limit : int = -1) -> int:
		var cur_limit = bytes.size()
		if limit != -1:
			cur_limit = limit
		var result = PBPacker.unpack_message(data, bytes, offset, cur_limit)
		if result == cur_limit:
			if PBPacker.check_required(data):
				if limit == -1:
					return PB_ERR.NO_ERRORS
			else:
				return PB_ERR.REQUIRED_FIELDS
		elif limit == -1 && result > 0:
			return PB_ERR.PARSE_INCOMPLETE
		return result
	
class ProtoPackage:
	func _init():
		var service
		
		__cmd = PBField.new("cmd", PB_DATA_TYPE.ENUM, PB_RULE.OPTIONAL, 1, true, DEFAULT_VALUES_3[PB_DATA_TYPE.ENUM])
		service = PBServiceField.new()
		service.field = __cmd
		data[__cmd.tag] = service
		
		__protocol = PBField.new("protocol", PB_DATA_TYPE.BYTES, PB_RULE.OPTIONAL, 2, true, DEFAULT_VALUES_3[PB_DATA_TYPE.BYTES])
		service = PBServiceField.new()
		service.field = __protocol
		data[__protocol.tag] = service
		
	var data = {}
	
	var __cmd: PBField
	func has_cmd() -> bool:
		if __cmd.value != null:
			return true
		return false
	func get_cmd():
		return __cmd.value
	func clear_cmd() -> void:
		data[1].state = PB_SERVICE_STATE.UNFILLED
		__cmd.value = DEFAULT_VALUES_3[PB_DATA_TYPE.ENUM]
	func set_cmd(value) -> void:
		__cmd.value = value
	
	var __protocol: PBField
	func has_protocol() -> bool:
		if __protocol.value != null:
			return true
		return false
	func get_protocol() -> PackedByteArray:
		return __protocol.value
	func clear_protocol() -> void:
		data[2].state = PB_SERVICE_STATE.UNFILLED
		__protocol.value = DEFAULT_VALUES_3[PB_DATA_TYPE.BYTES]
	func set_protocol(value : PackedByteArray) -> void:
		__protocol.value = value
	
	func _to_string() -> String:
		return PBPacker.message_to_string(data)
		
	func to_bytes() -> PackedByteArray:
		return PBPacker.pack_message(data)
		
	func from_bytes(bytes : PackedByteArray, offset : int = 0, limit : int = -1) -> int:
		var cur_limit = bytes.size()
		if limit != -1:
			cur_limit = limit
		var result = PBPacker.unpack_message(data, bytes, offset, cur_limit)
		if result == cur_limit:
			if PBPacker.check_required(data):
				if limit == -1:
					return PB_ERR.NO_ERRORS
			else:
				return PB_ERR.REQUIRED_FIELDS
		elif limit == -1 && result > 0:
			return PB_ERR.PARSE_INCOMPLETE
		return result
	
enum ProtoCmd {
	CS_REQ_EXAMPLE = 0,
	CS_RES_EXAMPLE = 1,
	TUNNEL_MAIN2WORKER_NEW_CLIENT = 2,
	TUNNEL_PACKAGE = 3,
	TUNNEL_CLIENT_FORWARD_MESSAGE = 4,
	TUNNEL_WEBSOCKET_BROADCAST = 5,
	TUNNEL_WORKER2OTHER_EVENT_NEW_CLIENT_CONNECTION = 6,
	TUNNEL_OTHER2WORKER_TEST = 7,
	LUA_TEST = 8,
	IPC_STREAM_AUTH_HANDSHAKE = 9,
	TUNNEL_WORKER2OTHER_LUAVM = 10,
	TUNNEL_OTHERLUAVM2WORKERCONN = 11,
	TUNNEL_WORKER2OTHER_EVENT_CLOSE_CLIENT_CONNECTION = 12,
	TUNNEL_OTHERLUAVM2WORKER_CLOSE_CLIENT_CONNECTION = 13,
	UDP_SAFESTOP_REQ = 14,
	UDP_SAFESTOP_RES = 15,
	CS_REQ_LOGIN = 2001,
	CS_RES_LOGIN = 2002,
	CS_MAP_NOTIFY_INIT_DATA = 2003,
	CS_REQ_MAP_PING = 2004,
	CS_RES_MAP_PONG = 2005,
	CS_REQ_MAP_INPUT = 2006,
	CS_MAP_NOTIFY_STATE_DATA = 2007,
	CS_MAP_ENTER_REQ = 2008,
	CS_MAP_ENTER_RES = 2009,
	CS_MAP_LEAVE_REQ = 2010,
	CS_MAP_LEAVE_RES = 2011,
	CS_MAP3D_NOTIFY_INIT_DATA = 2012,
	CS_REQ_MAP3D_PING = 2013,
	CS_RES_MAP3D_PONG = 2014,
	CS_REQ_MAP3D_INPUT = 2015,
	CS_MAP3D_NOTIFY_STATE_DATA = 2016,
	CS_MAP3D_ENTER_REQ = 2017,
	CS_MAP3D_ENTER_RES = 2018,
	CS_MAP3D_LEAVE_REQ = 2019,
	CS_MAP3D_LEAVE_RES = 2020,
	CS_REQ_MAP3D_SHOOT = 2021,
	CS_RES_MAP3D_SHOOT = 2022,
	CS_MAP3D_NOTIFY_BULLET = 2023,
	CS_MAP3D_NOTIFY_HIT_PLAYER = 2024,
	CS_MAP3D_NOTIFY_PLAYER_HURT = 2025,
	CS_MAP3D_NOTIFY_MAP_DATA = 2026,
	CS_MAP3D_NOTIFY_BULLET_WALL_HIT = 2027,
	CS_REQ_MAP3D_CHAT = 2028,
	CS_MAP3D_NOTIFY_CHAT = 2029,
	CS_REQ_MAP3D_SLEEP = 2030,
	CS_MAP3D_NOTIFY_SLEEP = 2031,
	DBSVRGO_WRITE_DBUSERRECORD_REQ = 3000,
	DBSVRGO_SELECT_DBUSERRECORD_REQ = 3001,
	DBSVRGO_SELECT_DBUSERRECORD_RES = 3002,
	CS_REQ_CREATE_USER = 3003,
	CS_RES_CREATE_USER = 3004,
	DBSVRGO_INSERT_DBUSERRECORD_REQ = 3005,
	DBSVRGO_INSERT_DBUSERRECORD_RES = 3006,
	DBSVRGO_SELECT_DBUSERRECORD_LOGIN_REQ = 3007,
	DBSVRGO_SELECT_DBUSERRECORD_LOGIN_RES = 3008
}

################ USER DATA END #################
