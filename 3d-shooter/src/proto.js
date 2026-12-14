// ============================================================
// proto.js — 协议定义 (protobufjs 运行时解析, 无构建步骤)
// 依赖链: config, libs → state → proto → net → ...
// ============================================================

import { protobuf } from "./libs.js";

// ---- 协议源 (与服务器 protocol/*.proto 保持一致) ----
const protoText = `
syntax="proto3";
package avant;
enum ProtoCmd{
    PROTO_CMD_CS_REQ_EXAMPLE = 0; PROTO_CMD_CS_RES_EXAMPLE = 1;
    PROTO_CMD_TUNNEL_MAIN2WORKER_NEW_CLIENT = 2; PROTO_CMD_TUNNEL_PACKAGE = 3;
    PROTO_CMD_TUNNEL_CLIENT_FORWARD_MESSAGE = 4; PROTO_CMD_TUNNEL_WEBSOCKET_BROADCAST = 5;
    PROTO_CMD_TUNNEL_WORKER2OTHER_EVENT_NEW_CLIENT_CONNECTION = 6; PROTO_CMD_TUNNEL_OTHER2WORKER_TEST = 7;
    PROTO_CMD_LUA_TEST = 8; PROTO_CMD_IPC_STREAM_AUTH_HANDSHAKE = 9;
    PROTO_CMD_TUNNEL_WORKER2OTHER_LUAVM = 10; PROTO_CMD_TUNNEL_OTHERLUAVM2WORKERCONN = 11;
    PROTO_CMD_TUNNEL_WORKER2OTHER_EVENT_CLOSE_CLIENT_CONNECTION = 12; PROTO_CMD_TUNNEL_OTHERLUAVM2WORKER_CLOSE_CLIENT_CONNECTION = 13;
    PROTO_CMD_UDP_SAFESTOP_REQ = 14; PROTO_CMD_UDP_SAFESTOP_RES = 15;
    PROTO_CMD_CS_REQ_LOGIN = 2001; PROTO_CMD_CS_RES_LOGIN = 2002;
    PROTO_CMD_CS_MAP_NOTIFY_INIT_DATA = 2003; PROTO_CMD_CS_REQ_MAP_PING = 2004;
    PROTO_CMD_CS_RES_MAP_PONG = 2005; PROTO_CMD_CS_REQ_MAP_INPUT = 2006;
    PROTO_CMD_CS_MAP_NOTIFY_STATE_DATA = 2007; PROTO_CMD_CS_MAP_ENTER_REQ = 2008;
    PROTO_CMD_CS_MAP_ENTER_RES = 2009; PROTO_CMD_CS_MAP_LEAVE_REQ = 2010;
    PROTO_CMD_CS_MAP_LEAVE_RES = 2011; PROTO_CMD_CS_MAP3D_NOTIFY_INIT_DATA = 2012;
    PROTO_CMD_CS_REQ_MAP3D_PING = 2013; PROTO_CMD_CS_RES_MAP3D_PONG = 2014;
    PROTO_CMD_CS_REQ_MAP3D_INPUT = 2015; PROTO_CMD_CS_MAP3D_NOTIFY_STATE_DATA = 2016;
    PROTO_CMD_CS_MAP3D_ENTER_REQ = 2017; PROTO_CMD_CS_MAP3D_ENTER_RES = 2018;
    PROTO_CMD_CS_MAP3D_LEAVE_REQ = 2019; PROTO_CMD_CS_MAP3D_LEAVE_RES = 2020;
    PROTO_CMD_CS_REQ_MAP3D_SHOOT = 2021; PROTO_CMD_CS_RES_MAP3D_SHOOT = 2022;
    PROTO_CMD_CS_MAP3D_NOTIFY_BULLET = 2023; PROTO_CMD_CS_MAP3D_NOTIFY_HIT_PLAYER = 2024;
    PROTO_CMD_CS_MAP3D_NOTIFY_PLAYER_HURT = 2025;
    PROTO_CMD_CS_MAP3D_NOTIFY_MAP_DATA = 2026; PROTO_CMD_CS_MAP3D_NOTIFY_BULLET_WALL_HIT = 2027;
    PROTO_CMD_CS_REQ_MAP3D_CHAT = 2028; PROTO_CMD_CS_MAP3D_NOTIFY_CHAT = 2029;
    PROTO_CMD_CS_REQ_MAP3D_SLEEP = 2030; PROTO_CMD_CS_MAP3D_NOTIFY_SLEEP = 2031;
    PROTO_CMD_DBSVRGO_WRITE_DBUSERRECORD_REQ = 3000; PROTO_CMD_DBSVRGO_SELECT_DBUSERRECORD_REQ = 3001;
    PROTO_CMD_DBSVRGO_SELECT_DBUSERRECORD_RES = 3002; PROTO_CMD_CS_REQ_CREATE_USER = 3003;
    PROTO_CMD_CS_RES_CREATE_USER = 3004; PROTO_CMD_DBSVRGO_INSERT_DBUSERRECORD_REQ = 3005;
    PROTO_CMD_DBSVRGO_INSERT_DBUSERRECORD_RES = 3006; PROTO_CMD_DBSVRGO_SELECT_DBUSERRECORD_LOGIN_REQ = 3007;
    PROTO_CMD_DBSVRGO_SELECT_DBUSERRECORD_LOGIN_RES = 3008;
}
enum ProtoErrCode{
    OK = 0;
    ERR_UNKNOW = 1;
    ERR_SERVICE_SAFESTOPED = 2;
    ERR_TARGET_MAP_NOT_FOUND = 1001;
    ERR_USERID_INPUT_INVALID = 1002;
    ERR_PASSWORD_INPUT_INVALID = 1003;
    ERR_USERID_OR_PASSWORD_NOTMATCH = 1004;
    ERR_MAP_FULL = 1005;
    ERR_CLIENT_VERSION_MISMATCH = 1006;
}
message ProtoPackage{ ProtoCmd cmd=1; bytes protocol=2; }
message ProtoCSReqLogin{ string userId=1; string password=2; string version=3; }
message ProtoCSResLogin{ int32 ret=1; string sessionId=2; string serverVersion=3; }
message ProtoCSMap3DNotifyInitData{ string userId=1; int32 x=2; int32 y=3; uint64 serverTime=4; int32 xSize=6; int32 ySize=7; int32 zSize=8; int32 mapId=9; int32 z=10; }
message ProtoCSReqMap3DInput{ int32 dirX=1; int32 dirY=2; int32 dirZ=3; uint32 seq=4; uint64 clientTime=5; }
message ProtoMap3DPlayerPayload{ string userId=1; int32 x=2; int32 y=3; int32 z=4; int32 vX=5; int32 vY=6; int32 vZ=7; uint32 lastSeq=8; uint64 lastClientTime=9; int32 hp=10; int32 maxHp=11; }
message ProtoCSMap3DNotifyStateData{ uint64 serverTime=1; repeated ProtoMap3DPlayerPayload players=2; }
message ProtoCSMap3DEnterReq{ uint32 mapId=1; }
message ProtoCSMap3DEnterRes{ int32 ret=1; uint32 mapId=2; }
message ProtoCSMap3DLeaveReq{ int32 nothing=1; }
message ProtoCSMap3DLeaveRes{ int32 ret=1; }
message ProtoCSReqCreateUser{ string userId=1; string password=2; }
message ProtoCSResCreateUser{ int32 ret=1; string userId=2; string password=3; uint64 userRecordID=4; }
message ProtoCSReqMap3DShoot{ string shooterId=1; int32 dirX=2; int32 dirY=3; int32 dirZ=4; int32 shootDist=5; uint64 clientTime=6; }
message ProtoCSResMap3DShoot{ int32 ret=1; int32 damage=2; }
message ProtoCSMap3DNotifyBullet{ string bulletId=1; string shooterId=2; int32 x=3; int32 y=4; int32 z=5; int32 dirX=6; int32 dirY=7; int32 dirZ=8; uint64 lifeTime=9; uint64 spawnTime=10; }
message ProtoCSMap3DNotifyHitPlayer{ string bulletId=1; string targetId=2; int32 damage=3; int32 targetX=4; int32 targetY=5; int32 targetZ=6; }
message ProtoCSMap3DNotifyPlayerHurt{ string targetId=1; int32 hp=2; int32 maxHp=3; int32 damage=4; int32 x=5; int32 y=6; int32 z=7; }
message ProtoCSReqMap3DPing{ uint64 clientTime=1; }
message ProtoCSResMap3DPong{ uint64 clientTime=1; uint64 serverTime=2; }
message ProtoMap3DBoxData{ int32 x=1; int32 y=2; int32 z=3; int32 w=4; int32 h=5; int32 d=6; uint32 color=7; bool collide=8; }
message ProtoMap3DBedData{ string bedId=1; int32 x=2; int32 y=3; int32 z=4; int32 w=5; int32 h=6; int32 d=7; int32 rotY=8; uint32 color=9; }
message ProtoCSMap3DNotifyMapData{ uint32 mapId=1; string name=2; int32 groundY=3; repeated ProtoMap3DBoxData boxes=4; int32 centerX=5; int32 centerZ=6; repeated ProtoMap3DBedData beds=7; }
message ProtoCSReqMap3DSleep{ string bedId=1; bool sleep=2; }
message ProtoCSMap3DNotifySleep{ string bedId=1; string userId=2; bool sleeping=3; int32 x=4; int32 y=5; int32 z=6; }
message ProtoCSMap3DNotifyBulletWallHit{ string bulletId=1; string shooterId=2; int32 x=3; int32 y=4; int32 z=5; }
message ProtoCSReqMap3DChat{ string msg=1; }
message ProtoCSMap3DNotifyChat{ string senderId=1; string msg=2; }
`;

const root = protobuf.parse(protoText).root;
const ProtoPackage = root.lookupType("avant.ProtoPackage");
export const Cmd = root.lookupEnum("avant.ProtoCmd").values;
// 错误码: 客户端版本不匹配 (与服务器 protocol/proto_err_code.proto 保持一致)
export const ERR_CLIENT_VERSION_MISMATCH = 1006;

export const T_Login = root.lookupType("avant.ProtoCSReqLogin");
export const T_LoginR = root.lookupType("avant.ProtoCSResLogin");
export const T_Init = root.lookupType("avant.ProtoCSMap3DNotifyInitData");
export const T_State = root.lookupType("avant.ProtoCSMap3DNotifyStateData");
export const T_Input = root.lookupType("avant.ProtoCSReqMap3DInput");
export const T_Enter = root.lookupType("avant.ProtoCSMap3DEnterReq");
export const T_EnterR = root.lookupType("avant.ProtoCSMap3DEnterRes");
export const T_Leave = root.lookupType("avant.ProtoCSMap3DLeaveReq");
export const T_LeaveR = root.lookupType("avant.ProtoCSMap3DLeaveRes");
export const T_CreateU = root.lookupType("avant.ProtoCSReqCreateUser");
export const T_CreateR = root.lookupType("avant.ProtoCSResCreateUser");
export const T_Shoot = root.lookupType("avant.ProtoCSReqMap3DShoot");
export const T_ShootR = root.lookupType("avant.ProtoCSResMap3DShoot");
export const T_Bullet = root.lookupType("avant.ProtoCSMap3DNotifyBullet");
export const T_Hit = root.lookupType("avant.ProtoCSMap3DNotifyHitPlayer");
export const T_Hurt = root.lookupType("avant.ProtoCSMap3DNotifyPlayerHurt");
export const T_Ping = root.lookupType("avant.ProtoCSReqMap3DPing");
export const T_Pong = root.lookupType("avant.ProtoCSResMap3DPong");
export const T_MapData = root.lookupType("avant.ProtoCSMap3DNotifyMapData");
export const T_WallHit = root.lookupType("avant.ProtoCSMap3DNotifyBulletWallHit");
export const T_Chat = root.lookupType("avant.ProtoCSReqMap3DChat");
export const T_ChatN = root.lookupType("avant.ProtoCSMap3DNotifyChat");
export const T_Sleep = root.lookupType("avant.ProtoCSReqMap3DSleep");
export const T_SleepN = root.lookupType("avant.ProtoCSMap3DNotifySleep");

/* ---------------- 编解码 ---------------- */
/** 外层信封: {cmd, protocol: Uint8Array} */
export { ProtoPackage };

/** 把 {cmd, type, obj} 编成要发送的字节流 (与原版 sendInner 一致) */
export function encode(cmd, type, obj) {
    const inner = type.encode(type.create(obj)).finish();
    return ProtoPackage.encode(ProtoPackage.create({ cmd, protocol: inner })).finish();
}

/** 把收到的字节流解成 {cmd, protocol: Uint8Array} (与原版 ws.onmessage 一致) */
export function decode(bytes) {
    return ProtoPackage.decode(bytes);
}
