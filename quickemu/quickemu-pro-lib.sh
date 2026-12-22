#!/usr/bin/env bash
# quickemu-pro-lib.sh — Extended multi-backend controller for Quickemu + Quickgui
# Supports: libvirt (ego-win), reims-ctl (macOS Metal 3), openharmony (Oniro), and standard quickemu VMs.

_qe_pro_read_conf() {
  local conf="$1"
  python3 - "$conf" <<'PYEOF'
import sys, shlex
conf_path = sys.argv[1]
vals = {}
with open(conf_path, "r", encoding="utf-8", errors="replace") as f:
    for raw in f:
        line = raw.strip()
        if not line or line.startswith("#") or "=" not in line:
            continue
        k, v = line.split("=", 1)
        k = k.strip()
        v = v.strip()
        if len(v) >= 2 and ((v[0] == '"' and v[-1] == '"') or (v[0] == "'" and v[-1] == "'")):
            v = v[1:-1]
        vals[k] = v
for k, v in vals.items():
    print(f"QE_{k.upper()}={shlex.quote(v)}")
PYEOF
}

_qe_pro_list_json() {
  local target_dir="${1:-${QUICKEMU_VM_DIR:-$HOME/vm}}"
  python3 - "$target_dir" <<'PYEOF'
import sys, os, glob, json, subprocess, re

target_dir = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 and sys.argv[1] else (os.environ.get("QUICKEMU_VM_DIR") or os.path.expanduser("~/vm"))

# 1. Host stats from /proc/meminfo & /proc/loadavg
meminfo = {}
with open("/proc/meminfo", "r") as f:
    for line in f:
        parts = line.split(":")
        if len(parts) == 2:
            k = parts[0].strip()
            v = int(parts[1].strip().split()[0]) // 1024  # MiB
            meminfo[k] = v

ram_total = meminfo.get("MemTotal", 0)
ram_avail = meminfo.get("MemAvailable", 0)
ram_used = max(0, ram_total - ram_avail)
swap_total = meminfo.get("SwapTotal", 0)
swap_free = meminfo.get("SwapFree", 0)
swap_used = max(0, swap_total - swap_free)
load1 = 0.0
try:
    with open("/proc/loadavg", "r") as f:
        load1 = float(f.read().split()[0])
except Exception:
    pass

# 2. Pre-fetch libvirt states & ps map once for speed
libvirt_states = {}
try:
    out = subprocess.check_output(
        ["virsh", "-c", "qemu:///system", "list", "--all", "--name"],
        stderr=subprocess.DEVNULL, text=True, timeout=3
    )
    for name in [x.strip() for x in out.splitlines() if x.strip()]:
        try:
            st = subprocess.check_output(
                ["virsh", "-c", "qemu:///system", "domstate", name],
                stderr=subprocess.DEVNULL, text=True, timeout=2
            ).strip().lower()
            libvirt_states[name] = st
        except Exception:
            pass
except Exception:
    pass

ps_rows = []
try:
    out = subprocess.check_output(
        ["ps", "-eo", "pid=,pcpu=,rss=,args="],
        stderr=subprocess.DEVNULL, text=True, timeout=3
    )
    for line in out.splitlines():
        m = re.match(r"^\s*(\d+)\s+([0-9.]+)\s+(\d+)\s+(.*)$", line)
        if m:
            ps_rows.append((int(m.group(1)), float(m.group(2)), int(m.group(3)) // 1024, m.group(4)))
except Exception:
    pass

def find_proc_by_substr(substr):
    for pid, cpu, rss, args in ps_rows:
        if "qemu-system" in args and substr in args:
            return pid, cpu, rss
    return None

def proc_stats_by_pid(pid):
    for p, cpu, rss, _ in ps_rows:
        if p == pid:
            return cpu, rss
    return 0.0, 0

def parse_conf(path):
    d = {}
    with open(path, "r", encoding="utf-8", errors="replace") as f:
        for raw in f:
            line = raw.strip()
            if not line or line.startswith("#") or "=" not in line:
                continue
            k, v = line.split("=", 1)
            k, v = k.strip(), v.strip()
            if len(v) >= 2 and ((v[0] == '"' and v[-1] == '"') or (v[0] == "'" and v[-1] == "'")):
                v = v[1:-1]
            d[k] = v
    return d

vms = []
if os.path.isdir(target_dir):
    for conf_path in sorted(glob.glob(os.path.join(target_dir, "*.conf"))):
        cfg = parse_conf(conf_path)
        if "guest_os" not in cfg:
            continue
        name = os.path.splitext(os.path.basename(conf_path))[0]
        backend = cfg.get("backend", "quickemu")
        active = False
        pid = None
        cpu_pct = 0.0
        rss_mib = 0
        ssh_port = cfg.get("ssh_port")
        spice_port = cfg.get("spice_port")

        if backend == "libvirt":
            dom = cfg.get("libvirt_domain", name)
            st = libvirt_states.get(dom, "")
            if st in ("running", "运行"):
                active = True
                hit = find_proc_by_substr(f"guest={dom},")
                if hit:
                    pid, cpu_pct, rss_mib = hit
        elif backend == "reims":
            reims_vm = cfg.get("reims_vm", "mac")
            pid_file = os.path.expanduser(f"~/.local/share/reims-ctl/vms/{reims_vm}/qemu.pid")
            if os.path.isfile(pid_file):
                try:
                    p = int(open(pid_file).read().strip())
                    os.kill(p, 0)
                    active = True
                    pid = p
                    cpu_pct, rss_mib = proc_stats_by_pid(p)
                except Exception:
                    pass
        elif backend == "openharmony":
            hdc_port = cfg.get("hdc_port", "55555")
            hit = find_proc_by_substr(f":{hdc_port}") or find_proc_by_substr("Oniro Emulator")
            if hit:
                active = True
                pid, cpu_pct, rss_mib = hit
        elif backend == "android":
            adb_port = cfg.get("android_adb_port", "15555")
            import subprocess as _sp
            try:
                out = _sp.check_output(["ps", "-eo", "pid=,args="], text=True)
                for l in out.splitlines():
                    if "qemu-system-x86_64" in l and "android.qcow2" in l:
                        parts = l.split(None, 1)
                        if len(parts) < 2:
                            continue
                        p = int(parts[0])
                        active = True
                        pid = p
                        cpu_pct, rss_mib = proc_stats_by_pid(p)
                        break
            except Exception:
                pass
        else:
            pid_file = os.path.join(target_dir, name, f"{name}.pid")
            if os.path.isfile(pid_file):
                try:
                    p = int(open(pid_file).read().strip())
                    os.kill(p, 0)
                    active = True
                    pid = p
                    cpu_pct, rss_mib = proc_stats_by_pid(p)
                except Exception:
                    pass
            ports_file = os.path.join(target_dir, name, f"{name}.ports")
            if os.path.isfile(ports_file):
                try:
                    for line in open(ports_file):
                        parts = line.strip().split(",")
                        if len(parts) >= 2:
                            if parts[0] == "ssh":
                                ssh_port = parts[1]
                            elif parts[0] == "spice":
                                spice_port = parts[1]
                except Exception:
                    pass

        vms.append({
            "name": name,
            "title": cfg.get("title", name),
            "guest_os": cfg.get("guest_os", "linux"),
            "backend": backend,
            "active": active,
            "pid": pid,
            "cpu_percent": round(cpu_pct, 1),
            "rss_mib": rss_mib,
            "cpu_cores": cfg.get("cpu_cores", ""),
            "ram": cfg.get("ram", ""),
            "resolution": cfg.get("resolution", ""),
            "bridge": cfg.get("bridge", ""),
            "graphics": cfg.get("graphics", ""),
            "ip": cfg.get("guest_ip", ""),
            "ssh_port": ssh_port,
            "ssh_user": cfg.get("ssh_user", ""),
            "ssh_key": cfg.get("ssh_key", ""),
            "spice_port": spice_port,
            "hdc_port": cfg.get("hdc_port"),
            "agent_cli": cfg.get("agent_cli", ""),
            "ctl_cli": cfg.get("ctl_cli", ""),
            "protected": cfg.get("protected", "false").lower() == "true",
            "conf_path": conf_path,
        })

print(json.dumps({
    "host": {
        "ram_total_mib": ram_total,
        "ram_used_mib": ram_used,
        "ram_avail_mib": ram_avail,
        "swap_total_mib": swap_total,
        "swap_used_mib": swap_used,
        "load1": load1,
    },
    "vms": vms,
}, ensure_ascii=False))
PYEOF
}

_qe_pro_update_conf() {
  local conf="$1" key="$2" val="$3"
  python3 - "$conf" "$key" "$val" <<'PYEOF'
import sys
conf, key, val = sys.argv[1], sys.argv[2], sys.argv[3]
lines = open(conf, "r", encoding="utf-8", errors="replace").read().splitlines()
out = []
found = False
for line in lines:
    if line.strip().startswith(f"{key}="):
        out.append(f'{key}="{val}"')
        found = True
    else:
        out.append(line)
if not found:
    out.append(f'{key}="{val}"')
with open(conf, "w", encoding="utf-8") as f:
    f.write("\n".join(out) + "\n")
PYEOF
}

_qe_pro_find_ohos_pid() {
  local hdc_port="${1:-55555}"
  local p=""
  p=$(ss -tlnp 2>/dev/null | grep ":${hdc_port} " | sed -n 's/.*pid=\([0-9]*\).*/\1/p' | head -n 1 || true)
  if [ -z "$p" ]; then
    # 只认 comm 字段是 qemu-system* 的进程，避免把 ps/awk/shell 自己的命令行匹配进来
    p=$(ps -eo pid=,comm=,args= | awk -v port=":${hdc_port}" '$2 ~ /^qemu-system/ && $0 ~ port {print $1; exit}')
  fi
  echo "$p"
}

_qe_pro_find_android_pid() {
  # Android-x86 VM started by android-vm: command line contains android.qcow2.
  local adb_port="${1:-15555}"
  local p=""
  p=$(ps -eo pid=,args= | awk -v port="127.0.0.1:${adb_port}" '/qemu-system-x86_64/ && /android\.qcow2/ && ($0 ~ port) {print $1; exit}')
  if [ -z "$p" ]; then
    p=$(ps -eo pid=,args= | awk '/qemu-system-x86_64/ && /android\.qcow2/ {print $1; exit}')
  fi
  echo "$p"
}

_qe_pro_dispatch() {
  # Check --list-json anywhere
  local i=0
  local argv=("$@")
  for ((i=0; i<${#argv[@]}; i++)); do
    if [ "${argv[$i]}" = "--list-json" ]; then
      local dir="${QUICKEMU_VM_DIR:-$HOME/vm}"
      if [ $((i+1)) -lt ${#argv[@]} ] && [ "${argv[$((i+1))]:0:1}" != "-" ]; then
        dir="${argv[$((i+1))]}"
      fi
      _qe_pro_list_json "$dir"
      return 0
    fi
  done

  # Parse --vm and extended flags
  local vm_conf="" action="start" out_path="" unlock_pw=""
  local set_cpus="" set_ram="" set_res="" set_bridge=""
  i=0
  while [ $i -lt ${#argv[@]} ]; do
    case "${argv[$i]}" in
      --vm)
        vm_conf="${argv[$((i+1))]:-}"
        i=$((i+2))
        ;;
      --shutdown)
        action="shutdown"; i=$((i+1)) ;;
      --kill)
        action="kill"; i=$((i+1)) ;;
      --focus-display)
        action="focus"; i=$((i+1)) ;;
      --unlock)
        action="unlock"; i=$((i+1)) ;;
      --password)
        unlock_pw="${argv[$((i+1))]:-}"; i=$((i+2)) ;;
      --screenshot)
        action="screenshot"
        if [ $((i+1)) -lt ${#argv[@]} ] && [ "${argv[$((i+1))]:0:1}" != "-" ]; then
          out_path="${argv[$((i+1))]}"
          i=$((i+2))
        else
          i=$((i+1))
        fi
        ;;
      --set-config)
        action="setconfig"; i=$((i+1)) ;;
      --cpus)
        set_cpus="${argv[$((i+1))]:-}"; i=$((i+2)) ;;
      --ram)
        set_ram="${argv[$((i+1))]:-}"; i=$((i+2)) ;;
      --resolution)
        set_res="${argv[$((i+1))]:-}"; i=$((i+2)) ;;
      --bridge)
        set_bridge="${argv[$((i+1))]:-}"; i=$((i+2)) ;;
      *)
        i=$((i+1)) ;;
    esac
  done

  [ -n "$vm_conf" ] || return 1
  local default_dir="${QUICKEMU_VM_DIR:-$HOME/vm}"
  if [ ! -f "$vm_conf" ] && [ -f "${default_dir}/${vm_conf}" ]; then
    vm_conf="${default_dir}/${vm_conf}"
  fi
  [ -f "$vm_conf" ] || return 1

  eval "$(_qe_pro_read_conf "$vm_conf")"
  local backend="${QE_BACKEND:-quickemu}"
  local vm_name
  vm_name="$(basename "$vm_conf" .conf)"
  local vm_dir
  vm_dir="$(dirname "$vm_conf")"

  # Hand standard quickemu VMs back to upstream quickemu for standard start/kill/delete
  if [ "$backend" = "quickemu" ] && [[ "$action" =~ ^(start|kill)$ ]]; then
    return 1
  fi

  case "$action" in
    setconfig)
      [ -n "$set_cpus" ] && _qe_pro_update_conf "$vm_conf" "cpu_cores" "$set_cpus"
      [ -n "$set_ram" ] && _qe_pro_update_conf "$vm_conf" "ram" "$set_ram"
      [ -n "$set_res" ] && _qe_pro_update_conf "$vm_conf" "resolution" "$set_res"
      [ -n "$set_bridge" ] && _qe_pro_update_conf "$vm_conf" "bridge" "$set_bridge"
      if [ "$backend" = "reims" ]; then
        local reims_vm="${QE_REIMS_VM:-mac}"
        local pid_file="$HOME/.local/share/reims-ctl/vms/${reims_vm}/qemu.pid"
        if [ ! -f "$pid_file" ] || ! kill -0 "$(cat "$pid_file" 2>/dev/null)" 2>/dev/null; then
          local args=()
          [ -n "$set_cpus" ] && args+=(--cpus "$set_cpus")
          [ -n "$set_ram" ] && args+=(--memory "$set_ram")
          [ -n "$set_res" ] && args+=(--resolution "$set_res")
          if [ ${#args[@]} -gt 0 ]; then
            PATH="$HOME/.cargo/bin:$PATH" reims-ctl set "$reims_vm" "${args[@]}"
          fi
        fi
      fi
      echo "CONFIG_UPDATED"
      return 0
      ;;

    start)
      case "$backend" in
        libvirt)
          local dom="${QE_LIBVIRT_DOMAIN:-$vm_name}"
          virsh -c qemu:///system start "$dom"
          ;;
        reims)
          local reims_vm="${QE_REIMS_VM:-mac}"
          PATH="$HOME/.cargo/bin:$PATH" reims-ctl start "$reims_vm"
          ;;
        android)
          "$HOME/.local/bin/android-vm" start
          ;;
        openharmony)
          local ohos_dir="${QE_OHOS_DIR:-${QUICKEMU_VM_DIR:-$HOME/vm}/openharmony/images}"
          local hdc_port="${QE_HDC_PORT:-55555}"
          local cpus="${QE_CPU_CORES:-4}"
          local ram="${QE_RAM:-3072M}"
          local res="${QE_RESOLUTION:-360x720}"
          if [ -n "$(_qe_pro_find_ohos_pid "$hdc_port")" ]; then
            echo "OpenHarmony already running"
            return 0
          fi
          GDK_BACKEND=x11 DISPLAY="${DISPLAY:-:0}" nohup "$ohos_dir/run.sh" -c "127.0.0.1:${hdc_port}" -s "$cpus" -m "$ram" -r "$res" --display gtk >"${ohos_dir%/images}/ohos.log" 2>&1 </dev/null &
          # Background auto-unlock & keepalive helper
          (
            for _ in $(seq 1 30); do
              if "$HOME/.local/bin/ohos-ctl" status >/dev/null 2>&1; then
                "$HOME/.local/bin/ohos-ctl" shell "power-shell wakeup; power-shell setmode 602; nohup sh -c 'while true; do sleep 300; power-shell wakeup >/dev/null 2>&1; done' >/dev/null 2>&1 &" >/dev/null 2>&1 || true
                sleep 0.5
                "$HOME/.local/bin/ohos-ctl" swipe 180 650 180 200 400 >/dev/null 2>&1 || true
                break
              fi
              sleep 1
            done
          ) >/dev/null 2>&1 </dev/null &
          ;;
      esac
      return 0
      ;;

    shutdown)
      case "$backend" in
        libvirt)
          virsh -c qemu:///system shutdown "${QE_LIBVIRT_DOMAIN:-$vm_name}" ;;
        reims)
          PATH="$HOME/.cargo/bin:$PATH" reims-ctl stop "${QE_REIMS_VM:-mac}" ;;
        android)
          "$HOME/.local/bin/android-vm" stop ;;
        openharmony)
          local hdc_port="${QE_HDC_PORT:-55555}"
          local pid
          pid="$(_qe_pro_find_ohos_pid "$hdc_port")"
          "$HOME/.local/bin/ohos-ctl" shell "reboot -p" >/dev/null 2>&1 || true
          sleep 2
          if [ -n "$pid" ] && kill -0 "$pid" 2>/dev/null; then
            kill "$pid" 2>/dev/null || true
          fi
          ;;
        quickemu)
          local pf="${vm_dir}/${vm_name}/${vm_name}.pid"
          [ -f "$pf" ] && kill -TERM "$(cat "$pf")" 2>/dev/null || true
          ;;
      esac
      return 0
      ;;

    kill)
      case "$backend" in
        libvirt)
          virsh -c qemu:///system destroy "${QE_LIBVIRT_DOMAIN:-$vm_name}" ;;
        reims)
          PATH="$HOME/.cargo/bin:$PATH" reims-ctl stop --force "${QE_REIMS_VM:-mac}" ;;
        android)
          "$HOME/.local/bin/android-vm" stop ;;
        openharmony)
          local pid
          pid="$(_qe_pro_find_ohos_pid "${QE_HDC_PORT:-55555}")"
          [ -n "$pid" ] && kill -9 "$pid" 2>/dev/null || true
          ;;
      esac
      return 0
      ;;

    focus)
      case "$backend" in
        libvirt)
          local port="${QE_SPICE_PORT:-5900}"
          local title="${QE_LIBVIRT_DOMAIN:-$vm_name}"
          local wid pid found=""
          # Wayland 下 xdotool 看不到原生窗口，改用进程判断是否已连上，
          # 避免每点一次「画面」就多开一个 spicy。
          # 注意：不能用 pgrep -f 匹配模式串，它会命中执行本函数的 shell 自身命令行。
          for pid in $(pgrep -x spicy 2>/dev/null); do
            if tr '\0' ' ' <"/proc/${pid}/cmdline" 2>/dev/null | grep -q -- "--title ${title}"; then
              found="$pid"
              break
            fi
          done
          if [ -n "$found" ]; then
            wid=$(DISPLAY="${DISPLAY:-:0}" xdotool search --name "${title}" 2>/dev/null | head -n 1 || true)
            [ -n "$wid" ] && DISPLAY="${DISPLAY:-:0}" xdotool windowactivate "$wid" 2>/dev/null || true
          else
            DISPLAY="${DISPLAY:-:0}" nohup spicy -h 127.0.0.1 -p "$port" --title "$title" >/dev/null 2>&1 </dev/null &
          fi
          ;;
        android)
          # Android 画面：优先 scrcpy（实时操控，无需 VNC 客户端）
          local adb_port="${QE_ANDROID_ADB_PORT:-15555}"
          local vnc_port="${QE_ANDROID_VNC_PORT:-5906}"
          local wid
          wid=$(DISPLAY="${DISPLAY:-:0}" xdotool search --name "Android" 2>/dev/null | tail -n 1 || true)
          if [ -n "$wid" ]; then
            DISPLAY="${DISPLAY:-:0}" xdotool windowactivate "$wid" 2>/dev/null || true
          elif command -v scrcpy >/dev/null 2>&1; then
            DISPLAY="${DISPLAY:-:0}" nohup scrcpy --serial "127.0.0.1:${adb_port}" \
              --window-title "Android-x86 9.0" >/dev/null 2>&1 </dev/null &
          elif command -v vncviewer >/dev/null 2>&1; then
            DISPLAY="${DISPLAY:-:0}" nohup vncviewer "127.0.0.1:${vnc_port}" >/dev/null 2>&1 </dev/null &
          else
            echo "ERROR: 需要 scrcpy 或 vncviewer 才能打开 Android 画面" >&2
            return 1
          fi
          ;;
        reims)
          local wid
          wid=$(DISPLAY="${DISPLAY:-:0}" xdotool search --name "Reims vGPU" 2>/dev/null | tail -n 1 || true)
          [ -n "$wid" ] && DISPLAY="${DISPLAY:-:0}" xdotool windowactivate "$wid" 2>/dev/null || true
          ;;
        openharmony)
          "$HOME/.local/bin/ohos-ctl" wakeup >/dev/null 2>&1 || true
          local wid
          wid=$(DISPLAY="${DISPLAY:-:0}" xdotool search --name "Oniro" 2>/dev/null | tail -n 1 || true)
          [ -n "$wid" ] && DISPLAY="${DISPLAY:-:0}" xdotool windowactivate "$wid" 2>/dev/null || true
          ;;
        quickemu)
          local pf="${vm_dir}/${vm_name}/${vm_name}.ports"
          local sp=""
          [ -f "$pf" ] && sp=$(awk -F, '$1=="spice"{print $2}' "$pf" | head -n 1)
          [ -n "$sp" ] && DISPLAY="${DISPLAY:-:0}" nohup spicy -h 127.0.0.1 -p "$sp" >/dev/null 2>&1 </dev/null &
          ;;
      esac
      return 0
      ;;

    unlock)
      case "$backend" in
        reims)
          local pw="${unlock_pw:-${QE_UNLOCK_SECRET:-}}"
          "$HOME/.local/bin/mac-vm-ctl" key shift >/dev/null 2>&1 || true
          sleep 0.4
          if [ -n "$pw" ]; then
            "$HOME/.local/bin/mac-vm-ctl" type "$pw"
            sleep 0.3
            "$HOME/.local/bin/mac-vm-ctl" key ret
          fi
          echo "UNLOCK_SENT"
          ;;
        openharmony)
          "$HOME/.local/bin/ohos-ctl" wakeup
          sleep 0.4
          "$HOME/.local/bin/ohos-ctl" swipe 180 650 180 200 400
          echo "UNLOCK_SENT"
          ;;
        *)
          echo "UNLOCK_NOT_APPLICABLE"
          ;;
      esac
      return 0
      ;;

    screenshot)
      local shots_dir="${QUICKEMU_VM_DIR:-$HOME/vm}/shots"
      mkdir -p "$shots_dir"
      local ts
      ts=$(date +%Y%m%d_%H%M%S)
      if [ -z "$out_path" ]; then
        out_path="${shots_dir}/${vm_name}_${ts}.png"
      fi
      case "$backend" in
        libvirt)
          local ppm="/tmp/_virsh_${vm_name}_${ts}.ppm"
          virsh -c qemu:///system screenshot "${QE_LIBVIRT_DOMAIN:-$vm_name}" "$ppm" >/dev/null
          python3 -c "from PIL import Image; Image.open('$ppm').save('$out_path')" 2>/dev/null || mv "$ppm" "$out_path"
          rm -f "$ppm"
          echo "$out_path"
          ;;
        reims)
          "$HOME/.local/bin/mac-vm-ctl" screenshot "$out_path"
          ;;
        android)
          "$HOME/.local/bin/android-ctl" screenshot "$out_path"
          ;;
        openharmony)
          if [[ "$out_path" == *.png ]]; then
            out_path="${out_path%.png}.jpeg"
          fi
          "$HOME/.local/bin/ohos-ctl" screenshot "$out_path"
          ;;
        *)
          echo "UNSUPPORTED_SCREENSHOT"
          return 1
          ;;
      esac
      return 0
      ;;
  esac
  return 1
}
