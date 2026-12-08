# SPDX-License-Identifier: GPL-2.0-or-later
"""R1: userspace RNDIS link over PyUSB, plus the bounded R1a / R1b runners.

USB operations performed (only with --execute, only after user approval):
- claim MI00 (RNDIS control, e0/01/03) and MI01 (CDC data, 0a) only;
- class control requests on MI00: SEND_ENCAPSULATED_COMMAND (21/00) and
  GET_ENCAPSULATED_RESPONSE (a1/01);
- interrupt IN 0x82 reads (notifications), bulk IN 0x81 reads, bulk OUT 0x01 writes;
- release both interfaces.
Not performed: reset, set_configuration, SET_INTERFACE, detach_kernel_driver,
any other interface (MI02 storage, MI03-07 vendor), any OS network interface.
Implicit libusb behaviour on macOS: endpoint halt clear after a timed-out read.

R1a: RNDIS init, MAC/MTU query, packet filter, passive frame census, ARP for the
goggles' documented address, answer ARP only for our own address, HALT.
R1b: R1a + the documented DJI UDP 9003 handshake (<= 3 sends, 1 s apart) and,
only if the goggles answer, documented ACKs for a bounded listen.
"""

from __future__ import annotations

import queue
import secrets
import struct
import threading
import time
from dataclasses import dataclass, field
from typing import Any, Callable, Dict, List, Optional

from . import rndis as R

HOST_IP = "192.168.60.1"
GOGGLES_IP = "192.168.60.2"
HOST_PORT = 12346
GOGGLES_PORT = 9003
CTRL_INTERFACE = 0
DATA_INTERFACE = 1
EP_NOTIFY = 0x82
EP_IN = 0x81
EP_OUT = 0x01
MAX_PACKET = 512

R1A_CAP_S = 10.0
R1B_CAP_S = 25.0
HANDSHAKE_MAX = 3
ACK_MIN_GAP_S = 1 / 60
WRITE_BUDGET_A = 40
WRITE_BUDGET_B = 3600  # 15 s x (60 periodic ACK/s + ~2 boundary ACKs per unit at ~50 units/s) + margin
H264_BYTE_BUDGET = 32 * 1024 * 1024


# ---------------------------------------------------------------------------- link
class RndisLink:
    """Minimal RNDIS host on two claimed interfaces of an already-configured device."""

    def __init__(self, dev: Any, usb_util: Any, usb_core: Any, clock: Callable[[], float] = time.monotonic,
                 read_timeout_ms: int = 200):
        self.dev, self.util, self.core = dev, usb_util, usb_core
        self.clock = clock
        self.read_timeout_ms = read_timeout_ms
        self.request_id = 0
        self.claimed: List[int] = []
        self.initialized = False
        self.mac: Optional[bytes] = None
        self.mtu: Optional[int] = None
        self.control_writes = 0
        self.bulk_writes = 0
        self.events: List[str] = []
        self._rx: "queue.Queue[bytes]" = queue.Queue(maxsize=4096)
        self._stop = threading.Event()
        self._reader: Optional[threading.Thread] = None
        self.reader_error: Optional[str] = None
        self.rx_transfers = 0
        self.rx_bytes = 0
        self.rx_malformed = 0
        self.last_keepalive = 0.0

    # -- lifecycle
    def open(self) -> None:
        for intf in (CTRL_INTERFACE, DATA_INTERFACE):
            self.util.claim_interface(self.dev, intf)
            self.claimed.append(intf)

    def _send_command(self, message: bytes) -> None:
        n = self.dev.ctrl_transfer(0x21, 0x00, 0, CTRL_INTERFACE, message, timeout=250)
        self.control_writes += 1
        if n != len(message):
            raise R.RndisError("short RNDIS control write")

    def command(self, message: bytes, timeout_s: float = 0.5) -> R.Completion:
        kind, _, rid = struct.unpack_from("<III", message)
        self._send_command(message)
        deadline = self.clock() + timeout_s
        while self.clock() < deadline:
            try:
                self.dev.read(EP_NOTIFY, 8, 10)
            except self.core.USBTimeoutError:
                pass
            data = bytes(self.dev.ctrl_transfer(0xA1, 0x01, 0, CTRL_INTERFACE, R.MAX_RESPONSE, timeout=100))
            c = R.parse_control_response(data)
            if c is None or c.request_id != rid:
                continue
            if c.kind != kind | R.COMPLETION_BIT:
                raise R.RndisError(f"completion type 0x{c.kind:08x} for request 0x{kind:08x}")
            if c.status != 0:
                raise R.RndisError(f"RNDIS request 0x{kind:x} failed, status 0x{c.status:08x}")
            return c
        raise R.RndisError(f"RNDIS request 0x{kind:x} timed out")

    def _next_id(self) -> int:
        self.request_id = (self.request_id + 1) & 0xFFFFFFFF or 1
        return self.request_id

    def initialize(self) -> Dict[str, Any]:
        init = self.command(R.build_initialize(self._next_id()))
        self.initialized = True
        mac = R.query_payload(self.command(R.build_query(self._next_id(), R.OID_802_3_CURRENT_ADDRESS)))
        if len(mac) != 6 or mac[0] & 1 or mac == b"\0" * 6:
            raise R.RndisError("invalid host MAC from device")
        mtu_raw = R.query_payload(self.command(R.build_query(self._next_id(), R.OID_GEN_MAXIMUM_FRAME_SIZE)))
        if len(mtu_raw) != 4:
            raise R.RndisError("invalid MTU response")
        mtu = struct.unpack("<I", mtu_raw)[0]
        if not 576 <= mtu <= 65535:
            raise R.RndisError(f"unsupported MTU {mtu}")
        self.command(R.build_set_u32(self._next_id(), R.OID_GEN_CURRENT_PACKET_FILTER,
                                     R.PACKET_FILTER_DIRECTED_BROADCAST))
        self.mac, self.mtu = mac, mtu
        self.last_keepalive = self.clock()
        max_transfer = struct.unpack_from("<I", init.raw, 36)[0] if len(init.raw) >= 40 else None
        return {"mtu": mtu, "device_max_transfer": max_transfer, "mac_is_local_admin": bool(mac[0] & 2)}

    def keepalive_if_due(self) -> None:
        if self.initialized and self.clock() - self.last_keepalive >= 3.0:
            self.command(R.build_keepalive(self._next_id()))
            self.last_keepalive = self.clock()

    def start_reader(self) -> None:
        self._reader = threading.Thread(target=self._read_loop, daemon=True, name="rndis-bulk-in")
        self._reader.start()

    def _read_loop(self) -> None:
        while not self._stop.is_set():
            try:
                data = bytes(self.dev.read(EP_IN, R.MAX_TRANSFER, self.read_timeout_ms))
            except self.core.USBTimeoutError:
                continue
            except Exception as exc:
                self.reader_error = str(exc)
                return
            self.rx_transfers += 1
            self.rx_bytes += len(data)
            try:
                frames = R.unwrap_packets(data, MAX_PACKET)
            except R.RndisError:
                self.rx_malformed += 1
                continue
            for f in frames:
                try:
                    self._rx.put_nowait(f)
                except queue.Full:
                    self.events.append("rx queue full; frame dropped")

    def recv(self, timeout_s: float) -> Optional[bytes]:
        try:
            return self._rx.get(timeout=max(0.0, timeout_s))
        except queue.Empty:
            return None

    def send_frame(self, frame: bytes) -> None:
        msg = R.wrap_packet(frame.ljust(60, b"\0"))
        if len(msg) % MAX_PACKET == 0:
            msg += b"\0"
        n = self.dev.write(EP_OUT, msg, 250)
        self.bulk_writes += 1
        if n != len(msg):
            raise R.RndisError("short RNDIS bulk write")

    def close(self) -> None:
        self._stop.set()
        if self._reader is not None:
            self._reader.join(1.0)
        try:
            if self.initialized:
                try:
                    self._send_command(R.build_halt(self._next_id()))
                except Exception as exc:
                    self.events.append(f"halt failed: {exc}")
        finally:
            for intf in reversed(self.claimed):
                try:
                    self.util.release_interface(self.dev, intf)
                except Exception as exc:
                    self.events.append(f"release MI{intf:02d} failed: {exc}")
            self.claimed = []


# ---------------------------------------------------------------------------- runner
@dataclass
class R1Result:
    stage: str
    status: str = "running"
    stop_reason: Optional[str] = None
    init: Dict[str, Any] = field(default_factory=dict)
    frames: Dict[str, int] = field(default_factory=dict)
    ipv4_peers: Dict[str, int] = field(default_factory=dict)
    udp_ports: Dict[str, int] = field(default_factory=dict)
    arp: Dict[str, Any] = field(default_factory=dict)
    session: Dict[str, Any] = field(default_factory=dict)
    writes: Dict[str, int] = field(default_factory=dict)
    duration_s: float = 0.0
    events: List[str] = field(default_factory=list)

    def to_json(self) -> Dict[str, Any]:
        return dict(self.__dict__)


def describe(stage: str, session: int = 0xDD3A, seed: int = 0xE9D0) -> Dict[str, Any]:
    rid = 1
    plan: Dict[str, Any] = {
        "stage": stage,
        "interfaces": "MI00 (RNDIS control) + MI01 (CDC data) only; MI02-MI07 untouched",
        "control_messages_hex": {
            "INITIALIZE": R.build_initialize(rid).hex(),
            "QUERY 802_3_CURRENT_ADDRESS": R.build_query(rid + 1, R.OID_802_3_CURRENT_ADDRESS).hex(),
            "QUERY GEN_MAXIMUM_FRAME_SIZE": R.build_query(rid + 2, R.OID_GEN_MAXIMUM_FRAME_SIZE).hex(),
            "SET PACKET_FILTER=9": R.build_set_u32(rid + 3, R.OID_GEN_CURRENT_PACKET_FILTER, 9).hex(),
            "KEEPALIVE (every 3 s)": R.build_keepalive(rid + 4).hex(),
            "HALT (on close)": R.build_halt(rid + 5).hex(),
        },
        "network": {"host": f"{HOST_IP}:{HOST_PORT}", "goggles": f"{GOGGLES_IP}:{GOGGLES_PORT}",
                    "arp": "<=3 who-has 192.168.60.2; reply only to who-has 192.168.60.1"},
        "never": ["reset", "set_configuration", "SET_INTERFACE", "driver detach", "OS network interface",
                  "DHCP/TCP/ICMP replies", "any traffic to other IPs/ports"],
        "caps": {"R1a_s": R1A_CAP_S, "R1b_s": R1B_CAP_S, "write_budget_a": WRITE_BUDGET_A,
                 "write_budget_b": WRITE_BUDGET_B},
    }
    if stage == "b":
        plan["dji_session"] = {
            "handshake_example_hex (session/seed randomised at run time)": R.build_handshake(session, seed).hex(),
            "handshake_max_sends": HANDSHAKE_MAX, "handshake_interval_s": 1.0,
            "acks": "type-6 every >=1/60 s while connected; type-4/6 at unit boundaries; 30 B with empty missing lists",
            "listen_after_reply_s": "<= 15",
            "stop": ["no type-0 reply after 3 handshakes", "ICMP port unreachable", "idle 2 s after connect",
                     "time cap", "write budget"],
            "success_is_not": "a handshake reply or type-1 state packets; only type-2 units that decode as "
                              "moving video matching the live goggles view (L3)",
        }
    return plan


def run(link: RndisLink, stage: str, listen_s: float = 10.0,
        h264_sink: Optional[Callable[[bytes], None]] = None,
        clock: Callable[[], float] = time.monotonic) -> R1Result:
    res = R1Result(stage=stage)
    cap = R1A_CAP_S if stage == "a" else R1B_CAP_S
    budget = WRITE_BUDGET_A if stage == "a" else WRITE_BUDGET_B
    t0 = clock()
    deadline = t0 + cap
    host_ip, goggles_ip = R.ip(HOST_IP), R.ip(GOGGLES_IP)
    st: Dict[str, Any] = {"goggles_mac": None, "arp_requests_sent": 0, "arp_replies_sent": 0,
                          "udp_writes": 0, "ip_ident": secrets.randbits(16), "icmp_unreachable": 0}

    def count(table: Dict[str, int], key: str) -> None:
        table[key] = table.get(key, 0) + 1

    def writes_total() -> int:
        return link.control_writes + link.bulk_writes

    def check_budget() -> None:
        if writes_total() >= budget:
            raise R.RndisError("write budget exhausted")

    def handle(frame: bytes) -> Optional[bytes]:
        """Census + ARP handling. Returns UDP payload from goggles:9003 → us:12346, else None."""
        try:
            eth = R.parse_ethernet(frame)
        except ValueError:
            count(res.frames, "malformed_eth")
            return None
        if eth.ethertype == R.ETH_ARP:
            count(res.frames, "arp")
            try:
                a = R.parse_arp(eth.body)
            except ValueError:
                count(res.frames, "malformed_arp")
                return None
            if a.op == 2 and a.spa == goggles_ip:
                st["goggles_mac"] = a.sha
            if a.op == 1 and a.spa == goggles_ip and st["goggles_mac"] is None:
                st["goggles_mac"] = a.sha
            if a.op == 1 and a.tpa == host_ip and link.mac is not None:
                check_budget()
                link.send_frame(R.ethernet(a.sha, link.mac, R.ETH_ARP,
                                           R.arp(2, link.mac, host_ip, a.sha, a.spa)))
                st["arp_replies_sent"] += 1
            return None
        if eth.ethertype != R.ETH_IPV4:
            count(res.frames, f"ethertype_0x{eth.ethertype:04x}")
            return None
        count(res.frames, "ipv4")
        try:
            pkt = R.parse_ipv4(eth.body)
        except ValueError:
            count(res.frames, "malformed_ipv4")
            return None
        count(res.ipv4_peers, f"{'.'.join(map(str, pkt.src))}->{'.'.join(map(str, pkt.dst))} p{pkt.proto}")
        if R.is_icmp_port_unreachable(pkt):
            st["icmp_unreachable"] += 1
            return None
        if pkt.proto != 17 or pkt.fragmented:
            if pkt.fragmented:
                count(res.frames, "ipv4_fragment_ignored")
            return None
        try:
            sport, dport, payload = R.parse_udp(pkt.payload)
        except ValueError:
            count(res.frames, "malformed_udp")
            return None
        count(res.udp_ports, f"{sport}->{dport}")
        if pkt.src == goggles_ip and pkt.dst == host_ip and sport == GOGGLES_PORT and dport == HOST_PORT:
            return payload
        return None

    def pump(until: float, on_udp: Optional[Callable[[bytes], None]] = None) -> None:
        while clock() < min(until, deadline):
            link.keepalive_if_due()
            if link.reader_error:
                raise R.RndisError(f"bulk IN error: {link.reader_error}")
            frame = link.recv(0.005 if on_udp else 0.05)
            if frame is None:
                if on_udp:
                    on_udp(b"")
                continue
            udp = handle(frame)
            if udp is not None and on_udp:
                on_udp(udp)

    try:
        res.init = link.initialize()
        link.start_reader()
        # ARP resolution of the documented goggles address.
        for _ in range(3):
            if st["goggles_mac"] is not None:
                break
            check_budget()
            link.send_frame(R.ethernet(R.BROADCAST, link.mac, R.ETH_ARP,
                                       R.arp(1, link.mac, host_ip, b"\0" * 6, goggles_ip)))
            st["arp_requests_sent"] += 1
            pump(clock() + 1.0)
        if stage == "a":
            pump(t0 + min(listen_s, cap) if listen_s else deadline)
            res.status = "completed"
            if st["goggles_mac"] is None:
                res.stop_reason = "no_arp_from_192.168.60.2"
            return res
        if st["goggles_mac"] is None:
            res.status, res.stop_reason = "stopped", "no_arp_from_192.168.60.2"
            return res
        _run_session(link, res, st, pump, clock, deadline, listen_s, h264_sink, check_budget)
    except R.RndisError as exc:
        res.status, res.stop_reason = "stopped", f"rndis_error: {exc}"
    finally:
        res.duration_s = round(clock() - t0, 3)
        res.arp = {"goggles_mac_seen": st["goggles_mac"] is not None,
                   "requests_sent": st["arp_requests_sent"], "replies_sent": st["arp_replies_sent"]}
        res.writes = {"control": link.control_writes, "bulk": link.bulk_writes, "udp": st["udp_writes"]}
        res.events = list(link.events)
        res.session.setdefault("icmp_port_unreachable", st["icmp_unreachable"])
        res.session.setdefault("rx_transfers", link.rx_transfers)
        res.session.setdefault("rx_malformed_transfers", link.rx_malformed)
    return res


def _run_session(link, res, st, pump, clock, deadline, listen_s, h264_sink, check_budget) -> None:
    session = secrets.randbits(16)
    seed = secrets.randbits(16) & R.SEQ_MASK
    video, control = R.ReceiveWindow(seed), R.ReceiveWindow(seed)
    reasm = R.Reassembler()
    s: Dict[str, Any] = {"connected_at": None, "last_rx": None, "last_ack": 0.0, "type_counts": {},
                         "invalid": 0, "units": 0, "h264_bytes": 0, "nal_types": {}, "handshakes": 0,
                         "acks": 0, "reply_len": None}
    host_ip, goggles_ip = R.ip(HOST_IP), R.ip(GOGGLES_IP)

    def send_udp(payload: bytes) -> None:
        check_budget()
        st["ip_ident"] = (st["ip_ident"] + 1) & 0xFFFF
        link.send_frame(R.ethernet(st["goggles_mac"], link.mac, R.ETH_IPV4,
                                   R.ipv4_udp(host_ip, goggles_ip, HOST_PORT, GOGGLES_PORT, payload, st["ip_ident"])))
        st["udp_writes"] += 1

    def ack(kind: int) -> None:
        send_udp(R.build_ack(session, kind, video, control, seed))
        s["acks"] += 1
        s["last_ack"] = clock()

    def on_udp(data: bytes) -> None:
        now = clock()
        reasm.expire(now)
        if s["connected_at"] is not None and now - s["last_ack"] >= R_ACK_GAP:
            ack(6)
        if not data:
            return
        try:
            pkt = R.parse_dji(data, session)
        except R.SessionError:
            s["invalid"] += 1
            return
        s["type_counts"][pkt.kind] = s["type_counts"].get(pkt.kind, 0) + 1
        if pkt.kind not in (0, 1, 2, 3):
            return
        if s["connected_at"] is None:
            s["connected_at"] = now
            s["reply_len"] = len(data)
        s["last_rx"] = now
        if pkt.kind == 2:
            try:
                frag = R.parse_video(pkt)
                video.observe(pkt.sequence, frag.sender_start)
                unit = reasm.add(frag, now)
            except R.SessionError:
                s["invalid"] += 1
                return
            if frag.part in (0, frag.count - 1):
                ack(4 if frag.part == frag.count - 1 else 6)
            if unit is not None:
                s["units"] += 1
                if s["h264_bytes"] + len(unit) <= H264_BYTE_BUDGET:
                    s["h264_bytes"] += len(unit)
                    if h264_sink:
                        h264_sink(unit)
                i = unit.find(b"\x00\x00\x01")
                while i != -1 and i + 3 < len(unit):
                    t = unit[i + 3] & 0x1F
                    s["nal_types"][t] = s["nal_types"].get(t, 0) + 1
                    i = unit.find(b"\x00\x00\x01", i + 3)
        elif pkt.kind == 3:
            control.observe(pkt.sequence, struct.unpack_from("<H", pkt.payload)[0])
            ack(6)
        elif pkt.kind == 1:
            video.advance_sender(struct.unpack_from("<H", pkt.payload)[0])
            control.advance_sender(struct.unpack_from("<H", pkt.payload, 8)[0])

    try:
        for _ in range(HANDSHAKE_MAX):
            send_udp(R.build_handshake(session, seed))
            s["handshakes"] += 1
            pump(clock() + 1.0, on_udp)
            if s["connected_at"] is not None or st["icmp_unreachable"]:
                break
        if st["icmp_unreachable"]:
            res.status, res.stop_reason = "stopped", "icmp_port_unreachable"
            return
        if s["connected_at"] is None:
            res.status, res.stop_reason = "stopped", "no_session_reply_after_3_handshakes"
            return
        end = min(s["connected_at"] + min(listen_s, 15.0), deadline)
        while clock() < end:
            pump(min(end, clock() + 0.25), on_udp)
            if s["last_rx"] is not None and clock() - s["last_rx"] > 2.0:
                res.status, res.stop_reason = "stopped", "idle_2s_after_connect"
                return
        res.status = "completed"
    finally:
        res.session.update({
            "handshakes_sent": s["handshakes"], "connected": s["connected_at"] is not None,
            "first_reply_len": s["reply_len"],
            "type_counts": {str(k): v for k, v in sorted(s["type_counts"].items())},
            "invalid_datagrams": s["invalid"], "acks_sent": s["acks"],
            "complete_units": s["units"], "incomplete_units_dropped": reasm.dropped,
            "h264_bytes_kept": s["h264_bytes"], "nal_types_seen": s["nal_types"],
            "video_fragments": s["type_counts"].get(2, 0),
        })


R_ACK_GAP = ACK_MIN_GAP_S


def open_link(libusb_path: Optional[str], bus: Optional[int], address: Optional[int]) -> RndisLink:
    """Select exactly one 2ca3:0020 whose MI00/MI01 match the observed RNDIS layout, then claim them."""
    from .analysis import select
    from .backend import BackendError, PyUsbBackend, _import_pyusb, convert_pyusb_device
    usb_core, usb_backend_mod = _import_pyusb()
    import usb.util as usb_util  # type: ignore
    backend = PyUsbBackend(libusb_path=libusb_path)._backend(usb_backend_mod)
    raws = list(usb_core.find(find_all=True, backend=backend, idVendor=0x2CA3, idProduct=0x0020))
    conv = [convert_pyusb_device(r) for r in raws]
    sel = select(conv, bus=bus, address=address, vid_pid="2ca3:0020")
    if sel["status"] != "ok":
        raise BackendError(f"device selection: {sel['status']} {sel['candidates']}")
    problem = rndis_layout_problem(sel["device"])
    if problem:
        raise BackendError(f"RNDIS layout mismatch: {problem}")
    link = RndisLink(raws[conv.index(sel["device"])], usb_util, usb_core)
    link.open()
    return link


def rndis_layout_problem(device) -> Optional[str]:
    want = {0: ("e0/01/03", {(0x82, "in", "interrupt")}), 1: ("0a/00/00", {(0x81, "in", "bulk"), (0x01, "out", "bulk")})}
    for cfg in device.configurations:
        for intf in cfg.interfaces:
            if intf.number in want and intf.alternate == 0:
                cls, eps = want.pop(intf.number)
                got = {(e.address, e.direction, e.transfer_type) for e in intf.endpoints}
                if intf.class_triple != cls or got != eps:
                    return f"MI{intf.number:02d} {intf.class_triple} {sorted(got)}"
    return f"missing {sorted(want)}" if want else None
