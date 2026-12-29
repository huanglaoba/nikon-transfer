#!/usr/bin/env python3
# -*- coding: utf-8 -*-
r"""
尼康 Z30 Wi-Fi PTP/IP 探针（Windows 直接用 python 运行，零第三方依赖）

用途：在写 iOS App 之前，先在 Windows 笔记本上连上 Z30 的热点，
      验证"尼康 PTP/IP 方言"握手、列举机内照片、取缩略图、分块下载是否通畅。

用法：
  1) 相机：网络菜单 -> 连接至智能设备 -> Wi-Fi 连接 -> 建立 Wi-Fi 连接（停在显示 SSID/密码的页面）
  2) 电脑：连上相机热点（SSID 形如 NIKON_Z30_xxxx），然后运行：
         python nikon_probe.py probe              # 握手 + 列文件清单（只读，不改相机）
         python nikon_probe.py probe --thumb 0    # 顺手取第 0 张的缩略图存到 .\probe_out
         python nikon_probe.py probe --download 0 --max-bytes 4000000   # 试下载第 0 张前 4MB
         python nikon_probe.py selftest           # 不连相机，用内置假相机自测
  3) 其它参数：--ip 192.168.1.1 --port 15740 --timeout 15 --limit 50 --out probe_out -v

注意：
  * 相机同一时间只接受一个 PTP/IP 客户端。请先杀掉 SnapBridge 等 App，
    并且上一次探针退出后等 5~10 秒再重试，否则相机可能拒接。
  * 只做读操作（OpenSession / 列文件 / 取缩略图 / 读文件），不会删除或改动相机里的照片。
r"""
import argparse
import os
import socket
import struct
import sys
import threading
import time

# ---------------------------------------------------------------- 常量
DEFAULT_IP = "192.168.1.1"
DEFAULT_PORT = 15740

# PTP/IP 包类型
T_INIT_CMD_REQ = 1
T_INIT_CMD_ACK = 2
T_INIT_EVENT_REQ = 3
T_INIT_EVENT_ACK = 4
T_INIT_FAIL = 5
T_CMD_REQ = 6
T_CMD_RESP = 7
T_EVENT = 8
T_START_DATA = 9
T_DATA = 10
T_CANCEL = 11
T_END_DATA = 12

# PTP 操作码
OP_GET_DEVICE_INFO = 0x1001
OP_OPEN_SESSION = 0x1002
OP_CLOSE_SESSION = 0x1003
OP_GET_STORAGE_IDS = 0x1004
OP_GET_OBJECT_HANDLES = 0x1007
OP_GET_OBJECT_INFO = 0x1008
OP_GET_OBJECT = 0x1009
OP_GET_THUMB = 0x100A
OP_GET_PARTIAL_OBJECT = 0x101B
OP_NIKON_GET_LARGE_THUMB = 0x90C4

# PTP 响应码
RC_OK = 0x2001
RC_NAMES = {
    0x2001: "OK",
    0x2002: "GeneralError",
    0x2003: "SessionNotOpen",
    0x2004: "InvalidTransactionID",
    0x2005: "OperationNotSupported",
    0x2006: "ParameterNotSupported",
    0x2007: "IncompleteTransfer",
    0x2008: "InvalidStorageId",
    0x2009: "InvalidObjectHandle",
    0x200A: "DevicePropNotSupported",
    0x200B: "InvalidObjectFormatCode",
    0x200C: "StoreFull",
    0x200D: "ObjectWriteProtected",
    0x200E: "StoreReadOnly",
    0x200F: "AccessDenied",
    0x2010: "NoThumbnailPresent",
    0x2011: "SelfTestFailed",
    0x2012: "PartialDeletion",
    0x2013: "StoreNotAvailable",
    0x2014: "SpecificationByFormatUnsupported",
    0x2015: "NoValidObjectInfo",
    0x2016: "InvalidCodeFormat",
    0x2017: "UnknownVendorCode",
    0x2018: "CaptureAlreadyTerminated",
    0x2019: "DeviceBusy",
    0x201A: "InvalidParentObject",
    0x201B: "InvalidDevicePropFormat",
    0x201C: "InvalidDevicePropValue",
    0x201D: "SessionAlreadyOpened",
    0x201E: "TransactionCancelled",
    0x201F: "SpecificationOfDestinationUnsupported",
    0xA000: "CameraBusy",
}

# PTP 对象格式码（只列常见的，用于打印）
FMT_NAMES = {
    0x0000: "未指定",
    0x3800: "未知图像",
    0x3801: "JPEG",
    0x380D: "HEIF",
    0x3811: "DNG",
    0x3812: "NEF(RAW)",
    0x380B: "MP4",
    0x300B: "MOV",
    0x300A: "AVI",
    0x300C: "MPEG",
    0x3802: "CR2",
    0x3803: "CR3",
    0x380E: "ARW",
    0x3001: "文件夹",
}

VERBOSE = False


def log(msg):
    print(msg, flush=True)


def vlog(msg):
    if VERBOSE:
        print("    [dbg] " + msg, flush=True)


class PtpIpError(Exception):
    pass


def hexdump(data, limit=160):
    """打印前 limit 字节的十六进制 + ASCII 预览。"""
    lines = []
    for i in range(0, min(len(data), limit), 16):
        chunk = data[i:i + 16]
        hx = " ".join("%02X" % b for b in chunk)
        asc = "".join(chr(b) if 32 <= b < 127 else "." for b in chunk)
        lines.append("      %04X  %-47s  %s" % (i, hx, asc))
    if len(data) > limit:
        lines.append("      ...（共 %d 字节）" % len(data))
    return "\n".join(lines)


def save_raw(out_dir, name, data):
    os.makedirs(os.path.join(out_dir, "raw"), exist_ok=True)
    path = os.path.join(out_dir, "raw", name)
    with open(path, "wb") as f:
        f.write(data)
    return path


# ---------------------------------------------------------------- PTP 数据集解析
def parse_ptp_string(buf, off):
    """PTP 字符串：1 字节字符数(含结尾 NUL) + UTF-16LE 字符。返回 (str, 新偏移)。"""
    if off >= len(buf):
        return "", len(buf)
    n = buf[off]
    off += 1
    raw = buf[off:off + n * 2]
    s = raw.decode("utf-16-le", errors="replace").rstrip("\x00")
    return s, off + n * 2


def parse_u32_array(buf, off):
    """count(u32) + count 个 u32。返回 (list, 新偏移)。"""
    if off + 4 > len(buf):
        return [], len(buf)
    (cnt,) = struct.unpack_from("<I", buf, off)
    off += 4
    cnt = min(cnt, 4096)  # 防御性上限
    arr = list(struct.unpack_from("<%dI" % cnt, buf, off)) if cnt else []
    return arr, off + cnt * 4


def _parse_device_info_with(buf, esize):
    """按数组元素宽度 esize（2 或 4 字节）解析设备信息。"""
    info = {}
    off = 0
    info["standard_version"] = struct.unpack_from("<H", buf, off)[0]; off += 2
    info["vendor_ext_id"] = struct.unpack_from("<I", buf, off)[0]; off += 4
    info["vendor_ext_version"] = struct.unpack_from("<H", buf, off)[0]; off += 2
    info["vendor_ext_desc"], off = parse_ptp_string(buf, off)
    info["functional_mode"] = struct.unpack_from("<H", buf, off)[0]; off += 2

    def arr(b, o):
        cnt = struct.unpack_from("<I", b, o)[0]; o += 4
        if cnt > 2048 or o + cnt * esize > len(b):
            raise ValueError("数组计数异常 %d @0x%X" % (cnt, o - 4))
        fmtc = "H" if esize == 2 else "I"
        return list(struct.unpack_from("<%d%s" % (cnt, fmtc), b, o)), o + cnt * esize

    ops, off = arr(buf, off)
    events, off = arr(buf, off)
    props, off = arr(buf, off)
    cap_formats, off = arr(buf, off)
    img_formats, off = arr(buf, off)
    info["manufacturer"], off = parse_ptp_string(buf, off)
    info["model"], off = parse_ptp_string(buf, off)
    info["device_version"], off = parse_ptp_string(buf, off)
    info["serial"], off = parse_ptp_string(buf, off)
    info["_ops"] = set(ops)
    info["_props"] = set(props)
    info["n_ops"] = len(ops)
    info["n_props"] = len(props)
    info["_elem_size"] = esize
    info["_consumed"] = off
    return info


def parse_device_info(buf):
    """解析 GetDeviceInfo 数据集。尼康 Z30 实测两个列表是 u16 元素，标准是 u32；
    这里先按 u16 试，解析不完整再退回 u32。"""
    err = None
    for esize in (2, 4):
        try:
            info = _parse_device_info_with(buf, esize)
            if info.get("model"):
                return info
        except Exception as e:  # noqa
            err = e
    return {"_parse_error": str(err)}


def parse_object_info(buf, handle_hint=None):
    """解析 GetObjectInfo 数据集。

    尼康方言：数据集里没有开头的 ObjectHandle 字段，直接从 StorageID 开始
    （比标准 PTP 短 4 字节）。这里按"第一个 u32 是否等于请求的句柄"自动识别，
    缺了就补回去，后面按标准偏移解析。
    """
    if handle_hint is not None and len(buf) >= 4 and struct.unpack_from("<I", buf, 0)[0] != handle_hint:
        buf = struct.pack("<I", handle_hint) + buf
    o = {}
    (o["handle"], o["storage_id"], o["format"], o["protection"],
     o["size"], o["thumb_format"], o["thumb_size"],
     o["thumb_w"], o["thumb_h"], o["img_w"], o["img_h"], o["img_depth"],
     o["parent"], o["assoc_type"], o["assoc_desc"], o["seq"]) = struct.unpack_from("<IIHHIHIIIIIIIHII", buf, 0)
    off = 56  # 定长部分 56 字节（ObjectHandle..SequenceNumber），其后是字符串
    o["filename"], off = parse_ptp_string(buf, off)
    o["capture_date"], off = parse_ptp_string(buf, off)
    o["mod_date"], off = parse_ptp_string(buf, off)
    return o


def fmt_ptp_time(s):
    """PTP 时间 'YYYYMMDDThhmmss' -> 'YYYY-MM-DD hh:mm:ss'"""
    s = (s or "").strip()
    if len(s) >= 15 and s[8] in "T ":
        return "%s-%s-%s %s:%s:%s" % (s[0:4], s[4:6], s[6:8], s[9:11], s[11:13], s[13:15])
    return s or "-"


def human_size(n):
    for unit in ("B", "KB", "MB", "GB"):
        if n < 1024 or unit == "GB":
            return ("%d%s" % (n, unit)) if unit == "B" else ("%.1f%s" % (n, unit))
        n /= 1024.0


# ---------------------------------------------------------------- PTP/IP 客户端
class PtpIpClient:
    def __init__(self, ip=DEFAULT_IP, port=DEFAULT_PORT, timeout=15.0, hostname="WindowsProbe"):
        self.ip = ip
        self.port = port
        self.timeout = timeout
        self.hostname = hostname
        self.cmd = None
        self.evt = None
        self.txid = 0
        self.conn_number = None

    # ---- 底层收发
    def _recv_exact(self, sock, n):
        buf = bytearray()
        while len(buf) < n:
            chunk = sock.recv(n - len(buf))
            if not chunk:
                raise PtpIpError("相机断开了连接（收到 0 字节）")
            buf += chunk
        return bytes(buf)

    def _read_packet(self, sock):
        head = self._recv_exact(sock, 8)
        length, ptype = struct.unpack("<II", head)
        if length < 8 or length > 128 * 1024 * 1024:
            raise PtpIpError("收到了异常的包长度 %d（协议对不上或数据流错位）" % length)
        payload = self._recv_exact(sock, length - 8) if length > 8 else b""
        vlog("recv type=%d len=%d" % (ptype, length))
        return ptype, payload

    def _send_packet(self, sock, ptype, payload=b""):
        if VERBOSE:
            vlog("send type=%d len=%d" % (ptype, 8 + len(payload)))
        sock.sendall(struct.pack("<II", 8 + len(payload), ptype) + payload)

    # ---- 握手
    def open(self):
        """建立命令连接 + 事件连接，完成尼康方言的 PTP/IP 握手。"""
        self.cmd = socket.create_connection((self.ip, self.port), timeout=self.timeout)
        self.cmd.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        self.cmd.settimeout(self.timeout)

        # 尼康方言 1：包头 = 长度在前、类型在后（已在 _send_packet 实现）
        # 尼康方言 2：GUID 固定 00112233..EEFF + UTF-16LE 主机名(NUL 结尾、无长度前缀) + u32 版本
        guid = bytes.fromhex("00112233445566778899AABBCCDDEEFF")
        name = self.hostname.encode("utf-16-le") + b"\x00\x00"
        payload = guid + name + struct.pack("<I", 0x00010000)
        self._send_packet(self.cmd, T_INIT_CMD_REQ, payload)

        ptype, data = self._read_packet(self.cmd)
        if ptype == T_INIT_FAIL:
            raise PtpIpError("相机回了 Init_Fail：可能已有其它客户端（SnapBridge/别的探针）占着会话，稍后重试")
        if ptype != T_INIT_CMD_ACK:
            raise PtpIpError("握手期望 Init_Command_Ack(2)，实际收到 type=%d" % ptype)
        if len(data) < 4:
            raise PtpIpError("Init_Command_Ack 太短：%d 字节" % len(data))
        self.conn_number = struct.unpack("<I", data[:4])[0]
        # 尼康方言 3：Ack 后面还跟着相机 GUID / 相机名 / 版本，这里只需要连接号
        vlog("Init_Command_Ack conn_number=0x%08X raw=%s" % (self.conn_number, data.hex()))

        # 事件连接
        self.evt = socket.create_connection((self.ip, self.port), timeout=self.timeout)
        self.evt.setsockopt(socket.IPPROTO_TCP, socket.TCP_NODELAY, 1)
        self.evt.settimeout(self.timeout)
        self._send_packet(self.evt, T_INIT_EVENT_REQ, struct.pack("<I", self.conn_number))
        ptype, data = self._read_packet(self.evt)
        if ptype != T_INIT_EVENT_ACK:
            raise PtpIpError("期望 Init_Event_Ack(4)，实际收到 type=%d" % ptype)
        self.evt.settimeout(None)  # 事件通道不设读超时

    def close(self):
        for s in (self.evt, self.cmd):
            try:
                if s:
                    s.close()
            except Exception:
                pass
        self.evt = self.cmd = None

    # ---- 事务
    def transact(self, opcode, params=(), data_out=None, data_in=False, timeout=None, what=""):
        """发一个 PTP 事务。返回 (响应码, 响应参数列表, 数据字节)。"""
        if self.cmd is None:
            raise PtpIpError("尚未连接")
        txid = self.txid
        self.txid = (self.txid + 1) & 0xFFFFFFFF

        if data_out is not None:
            dp = 1
        elif data_in:
            dp = 2
        else:
            dp = 0

        payload = struct.pack("<I", dp) + struct.pack("<HI", opcode, txid) + b"".join(
            struct.pack("<I", p & 0xFFFFFFFF) for p in params)
        vlog("txn %s opcode=0x%04X txid=%d dp=%d params=%s" % (what, opcode, txid, dp, [hex(p) for p in params]))
        self._send_packet(self.cmd, T_CMD_REQ, payload)

        if data_out is not None:
            self._send_packet(self.cmd, T_START_DATA, struct.pack("<IQ", txid, len(data_out)))
            off = 0
            chunk = 512 * 1024
            while off < len(data_out):
                piece = data_out[off:off + chunk]
                off += len(piece)
                is_last = off >= len(data_out)
                self._send_packet(self.cmd, T_END_DATA if is_last else T_DATA,
                                  struct.pack("<I", txid) + piece)

        self.cmd.settimeout(timeout or self.timeout)
        data = bytearray()
        resp_code = None
        resp_params = []
        deadline = time.time() + (timeout or self.timeout) * 4
        while True:
            if time.time() > deadline:
                raise PtpIpError("等待响应超时（操作 0x%04X）" % opcode)
            try:
                ptype, p = self._read_packet(self.cmd)
            except socket.timeout:
                raise PtpIpError("等待响应超时（操作 0x%04X %s）" % (opcode, what))
            if ptype == T_START_DATA:
                # txid u32 + 总长（u64；老规范 u32），忽略总长
                continue
            elif ptype in (T_DATA, T_END_DATA):
                data += p[4:]  # 跳过 txid
                continue
            elif ptype == T_CMD_RESP:
                if len(p) < 6:
                    raise PtpIpError("Cmd_Response 太短")
                resp_code, rtxid = struct.unpack_from("<HI", p, 0)
                n = (len(p) - 6) // 4
                resp_params = list(struct.unpack_from("<%dI" % n, p, 6)) if n else []
                break
            elif ptype == T_EVENT:
                continue  # 命令通道上偶尔混进事件，忽略
            else:
                raise PtpIpError("事务中收到未知包类型 %d" % ptype)
        self.cmd.settimeout(self.timeout)
        vlog("resp %s=0x%04X params=%s datalen=%d" % (
            RC_NAMES.get(resp_code, "?"), resp_code, [hex(x) for x in resp_params], len(data)))
        return resp_code, resp_params, bytes(data)

    def drain_events(self, timeout=0.2):
        """简单读一下事件通道里积压的事件（不阻塞主流程）。"""
        out = []
        if not self.evt:
            return out
        try:
            self.evt.settimeout(timeout)
            while True:
                ptype, p = self._read_packet(self.evt)
                if ptype == T_EVENT and len(p) >= 6:
                    code, = struct.unpack_from("<H", p, 0)
                    out.append(code)
        except Exception:
            pass
        finally:
            try:
                self.evt.settimeout(None)
            except Exception:
                pass
        return out


# ---------------------------------------------------------------- 业务层
def op_name(rc):
    return RC_NAMES.get(rc, "0x%04X" % rc)


def safe_transact(c, *a, **kw):
    rc, params, data = c.transact(*a, **kw)
    return rc, params, data


def pick_media(items, idx, log_fn):
    """如果选中的是文件夹/空对象，自动换成第一个真正的照片或视频。"""
    o = items[idx]
    if o.get("assoc_type") == 1 or o.get("size", 0) <= 0:
        for j, it in enumerate(items):
            if it.get("assoc_type") != 1 and it.get("size", 0) > 0:
                log_fn("      第 %d 项（%s）是文件夹/空对象，自动改用第 %d 项 %s" % (
                    idx, o.get("filename", "?"), j, it.get("filename", "?")))
                return j
    return idx


def probe(args):
    out_dir = args.out
    os.makedirs(out_dir, exist_ok=True)
    c = PtpIpClient(args.ip, args.port, timeout=args.timeout)

    log("== 尼康 Z30 PTP/IP 探针 ==")
    log("[1/6] 连接 %s:%d ..." % (args.ip, args.port))
    try:
        c.open()
    except socket.timeout:
        log("")
        log("[失败] 连接超时。排查清单：")
        log("  1. 电脑是否已连上相机热点（SSID 形如 NIKON_Z30_xxxx）？")
        log("  2. 相机是否停在 网络 -> 连接至智能设备 -> Wi-Fi 连接 -> 建立 Wi-Fi 连接 的页面？")
        log("  3. 相机是否被 SnapBridge 或上一个客户端占着？关掉它们，等 10 秒再试。")
        log("  4. 热点刚连上时 IP 可能还没分好：ipconfig 看一下默认网关是不是 %s。" % args.ip)
        return 2
    except (PtpIpError, OSError) as e:
        log("[失败] 握手/连接出错：%s" % e)
        return 2
    log("      握手成功（connection number = 0x%08X）" % c.conn_number)

    try:
        # OpenSession
        log("[2/6] OpenSession ...")
        rc, _, _ = c.transact(OP_OPEN_SESSION, [1], what="OpenSession")
        if rc == 0x2004:
            # 个别固件要求首个事务号从 1 开始；换 txid 重试一次
            log("      txid 0 被拒（InvalidTransactionID），改用 txid 从 1 开始重试 ...")
            c.txid = 1
            rc, _, _ = c.transact(OP_OPEN_SESSION, [1], what="OpenSession(retry)")
        if rc != RC_OK:
            log("      OpenSession 返回 %s（继续尝试后续操作）" % op_name(rc))

        # GetDeviceInfo
        log("[3/6] GetDeviceInfo ...")
        rc, _, data = c.transact(OP_GET_DEVICE_INFO, data_in=True, what="GetDeviceInfo")
        if rc != RC_OK:
            log("      GetDeviceInfo 返回 %s" % op_name(rc))
            return 3
        save_raw(out_dir, "deviceinfo.bin", data)
        di = parse_device_info(data)
        if args.hex:
            log(hexdump(data, 192))
        if di.get("_parse_error"):
            log("      [注意] 设备信息解析出错：%s（原始字节已存 raw/deviceinfo.bin）" % di["_parse_error"])
        log("      厂商=%s  型号=%s  固件=%s  序列号=%s" % (
            di.get("manufacturer", "?"), di.get("model", "?"), di.get("device_version", "?"), di.get("serial", "?")))
        log("      支持的操作数=%s  属性数=%s  (数据集 %d 字节)" % (di.get("n_ops"), di.get("n_props"), len(data)))

        # 存储卡
        log("[4/6] GetStorageIDs ...")
        storage_ids = []
        rc, _, data = c.transact(OP_GET_STORAGE_IDS, data_in=True, what="GetStorageIDs")
        if rc == RC_OK and data:
            storage_ids, _ = parse_u32_array(data, 0)
            log("      存储卡 ID：%s" % ", ".join("0x%08X" % s for s in storage_ids))
        else:
            log("      GetStorageIDs 返回 %s，改用哨兵 0xFFFFFFFF 枚举" % op_name(rc))
        if not storage_ids:
            storage_ids = [0xFFFFFFFF]

        # 枚举文件
        log("[5/6] GetObjectHandles / GetObjectInfo ...")
        handles = []
        for sid in storage_ids:
            rc, _, data = c.transact(OP_GET_OBJECT_HANDLES, [sid, 0, 0], data_in=True,
                                     what="GetObjectHandles(storage=0x%08X)" % sid)
            if rc != RC_OK or not data:
                log("      storage 0x%08X: %s" % (sid, op_name(rc)))
                continue
            arr, _ = parse_u32_array(data, 0)
            save_raw(out_dir, "handles_%08X.bin" % sid, data)
            log("      storage 0x%08X: %d 个对象，句柄: %s%s" % (
                sid, len(arr), ", ".join("0x%08X" % h for h in arr[:12]),
                " ..." if len(arr) > 12 else ""))
            handles.extend(arr)

        items = []
        for h in handles[:args.limit]:
            rc, _, d = c.transact(OP_GET_OBJECT_INFO, [h], data_in=True, timeout=min(args.timeout, 8),
                                  what="GetObjectInfo(0x%08X)" % h)
            ii = len(items)
            if rc == RC_OK and d:
                save_raw(out_dir, "objinfo_%d_%08X.bin" % (ii, h), d)
                if args.hex and ii < 2:
                    log("      GetObjectInfo(0x%08X) 原始数据 %d 字节:" % (h, len(d)))
                    log(hexdump(d, 160))
            if rc != RC_OK or len(d) < 56:
                items.append({"handle": h, "filename": "?", "size": 0, "format": 0, "capture_date": "", "err": op_name(rc)})
                continue
            o = parse_object_info(d, handle_hint=h)
            items.append(o)
        if len(handles) > args.limit:
            log("      （只查了前 %d 个，共 %d 个；可加 --limit 调大）" % (args.limit, len(handles)))

        # 打印清单
        log("")
        log("  #  句柄        大小      格式        拍摄时间            文件名")
        log("  -- ---------- ---------- ----------  ------------------  --------------------")
        for i, o in enumerate(items):
            fname = o.get("filename", "?")
            fcode = o.get("format", 0)
            fdesc = FMT_NAMES.get(fcode, "0x%04X" % fcode)
            log("  %2d 0x%08X %-10s %-11s %-19s %s%s" % (
                i, o["handle"], human_size(o.get("size", 0)), fdesc,
                fmt_ptp_time(o.get("capture_date", "")), fname,
                ("  [%s]" % o["err"]) if o.get("err") else ""))
        log("  共 %d 个对象" % len(items))

        # 顺便测缩略图
        if items and args.thumb is not None:
            idx = args.thumb
            if 0 <= idx < len(items):
                idx = pick_media(items, idx, log)
                o = items[idx]
                log("")
                log("[6/6] 取第 %d 张的缩略图（%s）..." % (idx, o.get("filename", "?")))
                ok = False
                rc, _, d = c.transact(OP_GET_THUMB, [o["handle"]], data_in=True, what="GetThumb")
                if rc == RC_OK and d:
                    path = os.path.join(out_dir, "thumb_%d.jpg" % idx)
                    open(path, "wb").write(d)
                    log("      GetThumb 成功 %d 字节 -> %s" % (len(d), path))
                    ok = True
                else:
                    log("      GetThumb 返回 %s，试尼康大缩略图 0x90C4 ..." % op_name(rc))
                    rc, _, d = c.transact(OP_NIKON_GET_LARGE_THUMB, [o["handle"]], data_in=True, what="GetLargeThumb")
                    if rc == RC_OK and d:
                        path = os.path.join(out_dir, "thumb_%d_large.jpg" % idx)
                        open(path, "wb").write(d)
                        log("      GetLargeThumb 成功 %d 字节 -> %s" % (len(d), path))
                        ok = True
                    else:
                        log("      GetLargeThumb 返回 %s" % op_name(rc))
                if ok:
                    jpg = open(path, "rb").read(4)
                    log("      文件头：%s（JPEG 应为 FF D8）" % jpg[:2].hex())

        # 试下载
        if items and args.download is not None:
            idx = args.download
            if 0 <= idx < len(items):
                idx = pick_media(items, idx, log)
                o = items[idx]
                want = o.get("size", 0)
                if args.max_bytes:
                    want = min(want, args.max_bytes)
                path = os.path.join(out_dir, "download_%d_%s" % (idx, o.get("filename", "x")))
                log("")
                log("开始试下载 #%d %s（%s，计划 %s）..." % (idx, o.get("filename", "?"), human_size(o.get("size", 0)), human_size(want)))
                t0 = time.time()
                got = 0
                chunk = args.chunk
                with open(path, "wb") as f:
                    while got < want:
                        n = min(chunk, want - got)
                        rc, _, d = c.transact(OP_GET_PARTIAL_OBJECT, [o["handle"], got, n], data_in=True,
                                              timeout=args.timeout, what="GetPartialObject(off=%d,n=%d)" % (got, n))
                        if rc != RC_OK or not d:
                            log("      GetPartialObject(off=%d, n=%d) 返回 %s，数据 %d 字节" % (got, n, op_name(rc), len(d)))
                            break
                        f.write(d)
                        got += len(d)
                        if got % (4 * 1024 * 1024) < chunk or got >= want:
                            el = max(time.time() - t0, 1e-6)
                            log("      已下载 %s / %s  (%.1f 秒, %.2f MB/s)" % (
                                human_size(got), human_size(want), el, got / 1e6 / el))
                log("      落盘 %d 字节 -> %s" % (got, path))
                if got >= 2:
                    head = open(path, "rb").read(4)
                    log("      文件头：%s" % head.hex())
                    if o.get("filename", "").upper().endswith((".JPG", ".JPEG", ".NEF")):
                        log("      JPEG 应为 ffd8 开头；NEF 应为 4949 2a00 (II*\\0) 或 4d4d 002a (MM\\0*)")

        log("")
        log("探针完成。如果上面能列出照片、缩略图能存成 .jpg，说明 WiFi PTP/IP 这条链路在这台 Z30 上通了。")
        return 0
    finally:
        try:
            c.transact(OP_CLOSE_SESSION, data_in=False, timeout=3, what="CloseSession")
        except Exception:
            pass
        c.close()


# ---------------------------------------------------------------- 内置假相机（自测用）
def _ptp_str(s):
    return bytes([len(s) + 1]) + (s + "\x00").encode("utf-16-le")


def _fake_device_info():
    ops = [OP_OPEN_SESSION, OP_CLOSE_SESSION, OP_GET_DEVICE_INFO, OP_GET_STORAGE_IDS,
           OP_GET_OBJECT_HANDLES, OP_GET_OBJECT_INFO, OP_GET_THUMB, OP_GET_PARTIAL_OBJECT]
    f = struct.pack("<HIH", 100, 6, 100) + _ptp_str("fake") + struct.pack("<H", 0)
    f += struct.pack("<I", len(ops)) + b"".join(struct.pack("<I", x) for x in ops)
    f += struct.pack("<I", 0) * 4  # events / props / capture formats / image formats
    f += _ptp_str("NIKON CORPORATION") + _ptp_str("NIKON Z 30") + _ptp_str("C 1.20") + _ptp_str("6000001")
    return f


def _fake_object_info(handle, name, size):
    s = struct.pack("<IIHHIHIIIIIIIHII", handle, 0x00010001, 0x3801, 0, size, 0x3801, 8192,
                    160, 120, 5568, 3712, 24, 0, 0, 0, 0)
    s += _ptp_str(name) + _ptp_str("20261229T101500") + _ptp_str("20261229T101500")
    return s


class FakeCamera(threading.Thread):
    def __init__(self, port):
        super().__init__(daemon=True)
        self.port = port
        self.stop = False
        self.srv = socket.socket()
        self.srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        self.srv.bind(("127.0.0.1", port))
        self.srv.listen(4)
        self.srv.settimeout(0.3)
        self.files = {"DSC_0001.JPG": 12345, "DSC_0002.NEF": 2500000, "DSC_0003.MOV": 9000000}
        self.handles = {0x1001 + i: n for i, n in enumerate(self.files)}

    @staticmethod
    def _recv(sock, n):
        b = b""
        while len(b) < n:
            c = sock.recv(n - len(b))
            if not c:
                raise ConnectionError()
            b += c
        return b

    def _pkt(self, sock):
        length, ptype = struct.unpack("<II", self._recv(sock, 8))
        return ptype, self._recv(sock, length - 8)

    @staticmethod
    def _send(sock, ptype, payload=b""):
        sock.sendall(struct.pack("<II", 8 + len(payload), ptype) + payload)

    def _serve(self, cmd):
        # 握手：先回 Init_Command_Ack，客户端才会开事件连接
        t, p = self._pkt(cmd)
        assert t == T_INIT_CMD_REQ, t
        # 校验尼康方言：GUID + utf16 名 + 版本
        assert p[:16] == bytes.fromhex("00112233445566778899AABBCCDDEEFF")
        assert p[-4:] == struct.pack("<I", 0x00010000)
        self._send(cmd, T_INIT_CMD_ACK, struct.pack("<I", 7) + "007".encode("utf-16-le") + b"\x00\x00" + struct.pack("<I", 0x00010000))
        evt, _ = self.srv.accept()
        t, p = self._pkt(evt)
        assert t == T_INIT_EVENT_REQ and struct.unpack("<I", p)[0] == 7
        self._send(evt, T_INIT_EVENT_ACK)
        while True:
            t, p = self._pkt(cmd)
            assert t == T_CMD_REQ
            dp, op, txid = struct.unpack_from("<IHI", p, 0)
            params = list(struct.unpack_from("<%dI" % ((len(p) - 10) // 4), p, 10)) if len(p) > 10 else []
            data = b""
            if op == OP_OPEN_SESSION:
                self._send(cmd, T_CMD_RESP, struct.pack("<HI", RC_OK, txid))
                continue
            elif op == OP_CLOSE_SESSION:
                self._send(cmd, T_CMD_RESP, struct.pack("<HI", RC_OK, txid))
                return
            elif op == OP_GET_DEVICE_INFO:
                data = _fake_device_info()
            elif op == OP_GET_STORAGE_IDS:
                data = struct.pack("<II", 1, 0x00010001)
            elif op == OP_GET_OBJECT_HANDLES:
                data = struct.pack("<I", len(self.handles)) + b"".join(struct.pack("<I", h) for h in self.handles)
            elif op == OP_GET_OBJECT_INFO:
                h = params[0]
                name = self.handles.get(h)
                if name is None:
                    self._send(cmd, T_CMD_RESP, struct.pack("<HI", 0x2009, txid))
                    continue
                data = _fake_object_info(h, name, self.files[name])
            elif op == OP_GET_THUMB:
                h = params[0]
                if self.handles.get(h, "").upper().endswith((".JPG", ".JPEG")):
                    # 只有 JPG 给缩略图，NEF/MOV 回 NoThumbnailPresent，模拟真机差异
                    data = b"\xff\xd8\xff\xe0" + b"THUMBNAIL-" * 200
                else:
                    self._send(cmd, T_CMD_RESP, struct.pack("<HI", 0x2010, txid))
                    continue
            elif op == OP_GET_PARTIAL_OBJECT:
                h, off, n = params[0], params[1], params[2]
                name = self.handles[h]
                blob = (b"\xff\xd8\xff\xe0" + bytes([65 + (i % 26) for i in range(256)])) * (self.files[name] // 260 + 1)
                data = blob[off:off + n]
            else:
                self._send(cmd, T_CMD_RESP, struct.pack("<HI", 0x2005, txid))
                continue
            # 数据阶段：StartData(u64) -> Data -> EndData -> CmdResponse
            if VERBOSE:
                print("    [fake] op=0x%04X data=%d" % (op, len(data)), flush=True)
            self._send(cmd, T_START_DATA, struct.pack("<IQ", txid, len(data)))
            cut = max(1, len(data) * 2 // 3)
            if cut:
                self._send(cmd, T_DATA, struct.pack("<I", txid) + data[:cut])
            self._send(cmd, T_END_DATA, struct.pack("<I", txid) + data[cut:])
            self._send(cmd, T_CMD_RESP, struct.pack("<HI", RC_OK, txid))

    def run(self):
        while not self.stop:
            try:
                cmd, _ = self.srv.accept()
            except socket.timeout:
                continue
            except OSError:
                break
            try:
                self._serve(cmd)
            except Exception:
                pass
            finally:
                try:
                    cmd.close()
                except Exception:
                    pass


def selftest(args):
    port = 15799  # 避开 15740，不干扰真机
    cam = FakeCamera(port)
    cam.start()
    log("== 自测：内置假相机监听 127.0.0.1:%d ==" % port)
    a = argparse.Namespace(ip="127.0.0.1", port=port, timeout=5, limit=20,
                           thumb=0 if args.thumb is None else args.thumb,
                           download=args.download,
                           max_bytes=args.max_bytes, chunk=4096 if args.chunk == 1024 * 1024 else args.chunk,
                           out=args.out or "probe_out_selftest", verbose=args.verbose, hex=args.hex)
    rc = probe(a)
    cam.stop = True
    cam.srv.close()
    log("自测退出码=%d（0 表示整条链路逻辑通过）" % rc)
    return rc


# ---------------------------------------------------------------- 入口
def main():
    ap = argparse.ArgumentParser(description="尼康 Z30 Wi-Fi PTP/IP 探针")
    ap.add_argument("mode", choices=["probe", "selftest"], nargs="?", default="probe")
    ap.add_argument("--ip", default=DEFAULT_IP)
    ap.add_argument("--port", type=int, default=DEFAULT_PORT)
    ap.add_argument("--timeout", type=float, default=15.0)
    ap.add_argument("--limit", type=int, default=200, help="最多查多少条 GetObjectInfo（默认 200）")
    ap.add_argument("--thumb", type=int, default=None, metavar="N", help="取第 N 张的缩略图")
    ap.add_argument("--download", type=int, default=None, metavar="N", help="试下载第 N 张")
    ap.add_argument("--max-bytes", type=int, default=0, help="试下载最多读多少字节（0=整张）")
    ap.add_argument("--chunk", type=int, default=1024 * 1024, help="GetPartialObject 分块大小（默认 1MiB）")
    ap.add_argument("--out", default="probe_out")
    ap.add_argument("--hex", action="store_true", help="打印设备信息/对象信息的原始字节十六进制")
    ap.add_argument("-v", "--verbose", action="store_true")
    args = ap.parse_args()
    global VERBOSE
    VERBOSE = args.verbose
    try:
        if args.mode == "selftest":
            sys.exit(selftest(args))
        sys.exit(probe(args) or 0)
    except KeyboardInterrupt:
        log("\n已中断")
        sys.exit(130)
    except PtpIpError as e:
        log("[错误] %s" % e)
        sys.exit(1)


if __name__ == "__main__":
    main()
