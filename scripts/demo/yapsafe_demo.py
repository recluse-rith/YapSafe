#!/usr/bin/env python3
"""YapSafe V2 four-minute live security demonstration runner.

Runs on an optional external observer VM (for example Kali in Parallels).
Scenario 1 uses a real TShark capture on the configured interface while
traffic traverses a transparent socat proxy; scenarios 2 and 3 use clearly
labelled controlled test injections on the relay/controller host.
"""
import datetime
import getpass
import json
import os
import secrets
import shlex
import signal
import socket
import subprocess
import sys
import time
import binascii


def run_cmd(cmd, **kwargs):
    kwargs.setdefault("stdin", subprocess.DEVNULL)
    return subprocess.run(cmd, **kwargs)

MAC_USER = os.environ.get("YAPSAFE_DEMO_MAC_USER") or getpass.getuser()
MAC_HOST = os.environ.get("YAPSAFE_DEMO_MAC_HOST", "10.211.55.2")
MAC_ROOT = os.environ.get("YAPSAFE_DEMO_MAC_ROOT", "")
KEY = os.path.expanduser("~/.ssh/id_ed25519_yapsafe_demo")
ART_BASE = os.path.expanduser("~/yapsafe-demo-artifacts")
RELAY_PORT = int(os.environ.get("YAPSAFE_DEMO_RELAY_PORT", "17001"))
KALI_IP = os.environ.get("YAPSAFE_DEMO_KALI_IP", "10.211.55.4")
KALI_IFACE = os.environ.get("YAPSAFE_DEMO_IFACE", "eth0")


def ssh_mac(remote_cmd, timeout=180):
    cmd = [
        "ssh", "-o", "BatchMode=yes", "-o", "LogLevel=ERROR", "-o", "ConnectTimeout=8",
        "-i", KEY, f"{MAC_USER}@{MAC_HOST}", remote_cmd,
    ]
    return run_cmd(cmd, capture_output=True, text=True, timeout=timeout)


def parse_kv(output):
    values = {}
    for line in output.splitlines():
        if "=" in line and not line.startswith("DEMO|"):
            k, v = line.split("=", 1)
            values[k.strip()] = v.strip()
    return values


def show_mac_output(output):
    for line in output.splitlines():
        if "=" in line or line.startswith("MAC_HARNESS_FAILED"):
            print("   ", line)


def preflight():
    if not MAC_ROOT:
        print("YAPSAFE_DEMO_MAC_ROOT is not set; run scripts/demo/prepare_demo.sh on the relay host or export it.")
        return False
    missing = []
    for tool in ("tshark", "socat", "ssh", "python3"):
        if run_cmd(["sh", "-c", f"command -v {tool}"], capture_output=True).returncode != 0:
            missing.append(tool)
    if missing:
        print("Missing on Kali: " + ", ".join(missing))
        print("No automatic package installation is performed.")
        return False
    if not os.path.isfile(KEY):
        print(f"Missing reverse SSH key: {KEY} (run scripts/demo/prepare_demo.sh on Mac)")
        return False
    try:
        r = ssh_mac("echo MAC_OK", timeout=20)
    except Exception as e:
        print(f"Cannot reach Mac test agent over SSH: {e}")
        return False
    if r.returncode != 0 or "MAC_OK" not in r.stdout:
        print("Cannot reach Mac test agent over SSH.")
        print((r.stderr or r.stdout).strip())
        return False
    return True


def new_run_dir():
    stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    path = os.path.join(ART_BASE, f"{stamp}-{secrets.token_hex(2)}")
    os.makedirs(path, exist_ok=True)
    return path


def run_worker(args, timeout=220):
    cmd = [
        "ssh", "-o", "BatchMode=yes", "-o", "LogLevel=ERROR", "-o", "ConnectTimeout=8",
        "-i", KEY, f"{MAC_USER}@{MAC_HOST}",
        f"{MAC_ROOT}/scripts/demo/demo_agent.sh " + " ".join(shlex.quote(a) for a in args),
    ]
    return run_cmd(cmd, capture_output=True, text=True, timeout=timeout)


def stop_process(proc, name="process", sig=signal.SIGTERM):
    if proc is None:
        return
    if proc.poll() is None:
        try:
            proc.send_signal(sig)
        except ProcessLookupError:
            return
        try:
            proc.wait(timeout=5)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait(timeout=3)


def scenario_1():
    run_dir = new_run_dir()
    marker = f"YAP-DEMO-CONF-{secrets.token_hex(8)}"
    pcap = os.path.join(run_dir, f"{KALI_IFACE}-port{RELAY_PORT}.pcapng")
    tshark_log = os.path.join(run_dir, "tshark.log")
    socat_log = os.path.join(run_dir, "socat.log")
    tshark = socat = None
    ok = False
    summary = {}
    print("SCENARIO 1 — PACKET INTERCEPTION / CONFIDENTIALITY")
    print(f"Marker to send: {marker}")
    try:
        with open(tshark_log, "w") as tl:
            tshark = subprocess.Popen(
                ["tshark", "-i", KALI_IFACE, "-f", f"tcp port {RELAY_PORT}", "-w", pcap],
                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=tl,
            )
        time.sleep(0.8)
        if tshark.poll() is not None:
            raise RuntimeError("TShark capture failed to start: " + open(tshark_log).read().strip())

        with open(socat_log, "w") as sl:
            socat = subprocess.Popen(
                ["socat", f"TCP-LISTEN:{RELAY_PORT},bind={KALI_IP},reuseaddr,fork", f"TCP:{MAC_HOST}:{RELAY_PORT}"],
                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=sl,
            )
        bound = False
        for _ in range(30):
            if socat.poll() is not None:
                raise RuntimeError("socat proxy failed to start: " + open(socat_log).read().strip())
            chk = run_cmd(["sh", "-c", f"ss -ltnH 'sport = :{RELAY_PORT}'"], capture_output=True, text=True)
            if chk.returncode == 0 and chk.stdout.strip():
                bound = True
                break
            time.sleep(0.1)
        if not bound:
            raise RuntimeError(f"Kali transparent proxy did not listen on port {RELAY_PORT}")
        time.sleep(0.5)

        print("Running real RelayController Alice/Bob through Kali proxy...")
        remote = run_cmd(
            [
                "ssh", "-o", "BatchMode=yes", "-o", "LogLevel=ERROR", "-o", "ConnectTimeout=8", "-i", KEY,
                f"{MAC_USER}@{MAC_HOST}",
                f"YAPSAFE_DEMO_MARKER={shlex.quote(marker)} "
                f"YAPSAFE_DEMO_RELAY={shlex.quote(KALI_IP + ':' + str(RELAY_PORT))} "
                f"{MAC_ROOT}/scripts/demo/demo_agent.sh scenario1",
            ], capture_output=True, text=True, timeout=220,
        )
        with open(os.path.join(run_dir, "mac-output.txt"), "w") as f:
            f.write(remote.stdout + ("\n" + remote.stderr if remote.stderr else ""))
        show_mac_output(remote.stdout)
        if remote.returncode != 0:
            print(remote.stderr.strip())
            raise RuntimeError(f"Mac scenario failed (rc={remote.returncode})")
        kv = parse_kv(remote.stdout)
        if kv.get("result") != "PASS" or kv.get("marker_received") != "true":
            raise RuntimeError("Mac scenario did not report PASS/marker_received=true")

        stop_process(socat)
        socat = None
        time.sleep(0.2)
        stop_process(tshark, "tshark", signal.SIGINT)
        tshark = None
        time.sleep(0.3)

        if not os.path.exists(pcap) or os.path.getsize(pcap) == 0:
            raise RuntimeError("TShark capture file is missing or empty")

        streams_out = run_cmd(
            ["tshark", "-r", pcap, "-Y", f"tcp.port=={RELAY_PORT}",
             "-T", "fields", "-e", "tcp.stream"],
            capture_output=True, text=True, timeout=30,
        )
        stream_ids = sorted({
            int(x.strip()) for x in streams_out.stdout.splitlines()
            if x.strip().isdigit()
        })
        wire_parts = []
        for sid in stream_ids:
            follow = run_cmd(
                ["tshark", "-r", pcap, "-q", "-z", f"follow,tcp,raw,{sid}"],
                capture_output=True, text=True, timeout=30,
            )
            for line in follow.stdout.splitlines():
                h = line.strip()
                if h and len(h) % 2 == 0 and all(c in "0123456789abcdefABCDEF" for c in h):
                    try:
                        wire_parts.append(binascii.unhexlify(h))
                    except binascii.Error:
                        pass
        wire = b"".join(wire_parts)
        envelope_count = 0
        ciphertext_envelopes = 0
        for line in wire.splitlines():
            try:
                obj = json.loads(line.decode("utf-8", "strict"))
            except Exception:
                continue
            if isinstance(obj, dict) and obj.get("type") == "msg":
                envelope_count += 1
                body = obj.get("body")
                if isinstance(body, dict) and isinstance(body.get("ciphertext"), str):
                    ciphertext_envelopes += 1
        with open(pcap, "rb") as pf:
            pcap_bytes = pf.read()
        marker_bytes = marker.encode("utf-8")
        marker_in_pcap = marker_bytes in pcap_bytes
        marker_in_wire = marker_bytes in wire
        packet_count = run_cmd(
            ["tshark", "-r", pcap, "-Y", f"tcp.port=={RELAY_PORT}", "-T", "fields", "-e", "frame.number"],
            capture_output=True, text=True, timeout=30,
        ).stdout
        packets = len([x for x in packet_count.splitlines() if x.strip()])
        summary = {
            "result": "PASS" if (envelope_count > 0 and ciphertext_envelopes > 0 and not marker_in_pcap and not marker_in_wire) else "FAIL",
            "marker": marker,
            "packets_captured": packets,
            "capture_bytes": len(pcap_bytes),
            "encrypted_msg_envelopes": envelope_count,
            "ciphertext_envelopes": ciphertext_envelopes,
            "marker_in_raw_capture": str(marker_in_pcap).lower(),
            "marker_in_decoded_tcp_payload": str(marker_in_wire).lower(),
            "authenticated_delivery": kv.get("marker_received") == "true",
        }
        ok = (
            summary["result"] == "PASS"
            and packets > 0
            and envelope_count > 0
            and ciphertext_envelopes > 0
            and not marker_in_pcap
            and not marker_in_wire
        )
        print(f"Captured packets on port {RELAY_PORT}: {packets} ({len(pcap_bytes)} pcap bytes)")
        print(f"Encrypted `type:msg` envelopes on wire: {envelope_count} (with ciphertext: {ciphertext_envelopes})")
        print(f"Plaintext marker present in raw capture: {marker_in_pcap}")
        print(f"Plaintext marker present in decoded TCP payload: {marker_in_wire}")
        print("Application delivered exact marker to Bob: True")
    except Exception as e:
        summary = {"result": "FAIL", "error": str(e)}
        print(f"FAIL: {e}")
    finally:
        stop_process(socat)
        stop_process(tshark, "tshark", signal.SIGINT)
    summary["artifact_dir"] = run_dir
    with open(os.path.join(run_dir, "scenario1-result.txt"), "w") as f:
        for k, v in summary.items():
            f.write(f"{k}={v}\n")
    print(f"Artifacts: {run_dir}")
    print("RESULT:", "PASS" if ok else "FAIL")
    return ok


def scenario_controlled(number):
    titles = {
        2: "SCENARIO 2 — CIPHERTEXT TAMPERING / AUTHENTICATION",
        3: "SCENARIO 3 — TRUSTED-IDENTITY IMPERSONATION",
    }
    run_dir = new_run_dir()
    print(titles[number])
    if number == 2:
        print("Controlled injection: Mac in-process proxy flips one ciphertext bit.")
    else:
        print("Controlled injection: test harness supplies a different key for the pinned peer ID.")
    try:
        r = run_worker([f"scenario{number}"], timeout=220)
        output = r.stdout + ("\n" + r.stderr if r.stderr else "")
        with open(os.path.join(run_dir, "mac-output.txt"), "w") as f:
            f.write(output)
        show_mac_output(r.stdout)
        if r.returncode != 0:
            print(r.stderr.strip())
            raise RuntimeError(f"Mac scenario failed (rc={r.returncode})")
        kv = parse_kv(r.stdout)
        if number == 2:
            passed = (
                kv.get("result") == "PASS"
                and kv.get("tampered_delivered_as_plaintext") == "false"
                and kv.get("legit2_received_after_warning") == "true"
                and kv.get("warning_event") == "AUTHENTICATION_FAILED"
            )
        else:
            passed = (
                kv.get("result") == "PASS"
                and kv.get("identity_change_detected") == "true"
                and kv.get("pinned_key_preserved") == "true"
                and kv.get("connection_authorized") == "false"
                and kv.get("blocked") == "true"
            )
        if not passed:
            raise RuntimeError("Expected evidence fields were not all present/passing")
        with open(os.path.join(run_dir, f"scenario{number}-result.txt"), "w") as f:
            f.write(r.stdout)
        print(f"Artifacts: {run_dir}")
        print("RESULT: PASS")
        return True
    except Exception as e:
        print(f"FAIL: {e}")
        with open(os.path.join(run_dir, f"scenario{number}-result.txt"), "w") as f:
            f.write(f"result=FAIL\nerror={e}\n")
        print(f"Artifacts: {run_dir}")
        print("RESULT: FAIL")
        return False


def main():
    print("YAPSAFE SECURITY DEMONSTRATION")
    print("1. Packet interception")
    print("2. Ciphertext tampering")
    print("3. Identity impersonation")
    print("4. Exit")
    if not preflight():
        return 2
    while True:
        try:
            choice = input("\nSelect 1-4: ").strip()
        except (EOFError, KeyboardInterrupt):
            print()
            return 0
        if choice in ("1", "2", "3"):
            if choice == "1":
                ok = scenario_1()
            else:
                ok = scenario_controlled(int(choice))
            print("Press Enter to return to menu...")
            try:
                input()
            except (EOFError, KeyboardInterrupt):
                print()
                return 0
        elif choice in ("4", "q", "Q", "exit"):
            print("Exiting.")
            return 0
        else:
            print("Choose 1, 2, 3, or 4.")


if __name__ == "__main__":
    sys.exit(main())
