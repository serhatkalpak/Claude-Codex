#!/data/data/com.termux/files/usr/bin/bash
# Tek kurulum: Ubuntu + Free Claude Code + terminal asistani. Termux'ta calistir.
set -euo pipefail

pkg update -y
pkg install -y proot-distro
proot-distro login ubuntu -- true 2>/dev/null || proot-distro install ubuntu

proot-distro login ubuntu -- bash -c 'mkdir -p /root/proje'

proot-distro login ubuntu -- bash -c 'cat > /root/ai.py' <<'AI_SON'
#!/usr/bin/env python3
"""FCC'ye baglanan kucuk terminal asistani."""
import json, os, shutil, subprocess, sys, time, urllib.error, urllib.request
from pathlib import Path

URL = "http://127.0.0.1:8082"
ROOT = Path.cwd().resolve()
LOG = Path.home() / "ai-server.log"

def prop(name, desc, *args):
    return {"name": name, "description": desc, "input_schema": {
        "type": "object", "properties": {a: {"type": "string"} for a in args},
        "required": list(args)}}

TOOLS = [
    prop("list_files", "List a folder", "path"),
    prop("read_file", "Read a text file", "path"),
    prop("write_file", "Write a whole text file", "path", "content"),
    prop("run_command", "Run a shell command", "command"),
]

def safe(path):
    p = (ROOT / path).resolve()
    if p != ROOT and ROOT not in p.parents:
        raise ValueError("Proje klasoru disina cikilamaz")
    return p

def ask(question):
    return input(f"{question} [e/h]: ").strip().lower() == "e"

def run_tool(name, a):
    try:
        if name == "list_files":
            return "\n".join(sorted(os.listdir(safe(a["path"])))) or "(bos)"
        if name == "read_file":
            return safe(a["path"]).read_text(encoding="utf-8")[:20000]
        if name == "write_file":
            p = safe(a["path"])
            print(f"\n--- {p} ---\n{a['content']}\n---")
            if not ask("Bu dosya yazilsin mi?"):
                return "User refused"
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(a["content"], encoding="utf-8")
            return "Written"
        if name == "run_command":
            print(f"\n$ {a['command']}")
            if not ask("Bu komut calissin mi?"):
                return "User refused"
            r = subprocess.run(a["command"], shell=True, cwd=ROOT,
                               capture_output=True, text=True, timeout=120)
            out = (r.stdout + r.stderr)[-10000:]
            print(out)
            return f"exit={r.returncode}\n{out}"
        return "Unknown tool"
    except Exception as e:
        return f"Error: {e}"

def up():
    try:
        urllib.request.urlopen(URL + "/health", timeout=2)
        return True
    except urllib.error.HTTPError:
        return True
    except OSError:
        return False

def start_server():
    if up():
        return
    exe = shutil.which("fcc-server") or str(Path.home() / ".local/bin/fcc-server")
    if not Path(exe).exists():
        sys.exit("fcc-server yok. Once kur.sh calistir.")
    print("Sunucu baslatiliyor...")
    with LOG.open("a") as log:
        subprocess.Popen([exe], stdout=log, stderr=log, start_new_session=True)
    for _ in range(60):
        time.sleep(1)
        if up():
            return
    sys.exit(f"Sunucu acilmadi. Hata kaydi: {LOG}")

def call(messages, model="claude-sonnet-4-5", tools=None, system=None):
    body = {"model": model, "max_tokens": 4096, "stream": False,
            "system": system or f"You are a coding assistant in {ROOT}. Use tools to work "
                                "with files. Reply in simple Turkish.",
            "tools": tools or TOOLS, "messages": messages}
    req = urllib.request.Request(URL + "/v1/messages", json.dumps(body).encode(),
                                 {"Content-Type": "application/json"})
    with urllib.request.urlopen(req, timeout=300) as r:
        return json.load(r)

def main():
    start_server()
    messages = []
    print(f"Hazir. Klasor: {ROOT}  (cikis: q)")
    while True:
        text = input("\nSen: ").strip()
        if text == "q":
            break
        if not text:
            continue
        mark = len(messages)
        messages.append({"role": "user", "content": text})
        try:
            for _ in range(15):
                content = call(messages)["content"]
                messages.append({"role": "assistant", "content": content})
                results = []
                for b in content:
                    if b["type"] == "text":
                        print("\nAI:", b["text"])
                    elif b["type"] == "tool_use":
                        results.append({"type": "tool_result", "tool_use_id": b["id"],
                                        "content": run_tool(b["name"], b["input"])})
                if not results:
                    break
                messages.append({"role": "user", "content": results})
            else:
                print("Adim siniri doldu.")
                del messages[mark:]
        except urllib.error.HTTPError as e:
            print("HATA:", e.code, e.read().decode(errors="replace")[:1000])
            del messages[mark:]
        except (OSError, ValueError, KeyError) as e:
            print("HATA:", e)
            del messages[mark:]

if __name__ == "__main__":
    try:
        main()
    except (KeyboardInterrupt, EOFError):
        print()
AI_SON

proot-distro login ubuntu -- bash -c 'cat > /root/ekip.py' <<'EKIP_SON'
#!/usr/bin/env python3
"""Ajan ekibi: her modele ayri gorev. FCC uzerinden calisir."""
import json, sys, urllib.request
from pathlib import Path
import ai

CFG = Path.home() / "ekip.json"
READ = [t for t in ai.TOOLS if t["name"] in ("list_files", "read_file")]
ROLES = {
    "planlayici": (READ, "Make a short numbered plan for the task. Do not write code."),
    "kodlayici": (ai.TOOLS, "Implement the plan by writing complete files."),
    "denetci": (READ, "Read the files. Report real bugs and missing parts. "
                      "If all is fine, reply exactly: ONAY"),
    "sunucu": (READ, "Present the project: what was built, files, how to run, "
                     "what is untested, open problems."),
}

def models():
    with urllib.request.urlopen(ai.URL + "/v1/models?view=messages", timeout=60) as r:
        return [m["id"] for m in json.load(r)["data"]]

def choose():
    found = models()
    if not found:
        sys.exit("Model yok. Once 'ai panel' ile saglayici ekle.")
    word = input("Model ara (bos = hepsi): ").lower()
    shown = [m for m in found if word in m.lower()][:40] or found[:40]
    for i, m in enumerate(shown, 1):
        print(f"{i:3}. {m}")
    cfg = {}
    for role in ROLES:
        while role not in cfg:
            n = input(f"{role} icin numara: ")
            if n.isdigit() and 0 < int(n) <= len(shown):
                cfg[role] = shown[int(n) - 1]
    CFG.write_text(json.dumps(cfg, indent=2))
    return cfg

def agent(role, model, text):
    tools, duty = ROLES[role]
    allowed = {t["name"] for t in tools}
    print(f"\n=== {role.upper()} ({model}) ===")
    messages = [{"role": "user", "content": text}]
    said = []
    for _ in range(20):
        content = ai.call(messages, model, tools,
                          f"{duty} Project folder: {ai.ROOT}. Reply in simple Turkish.")["content"]
        messages.append({"role": "assistant", "content": content})
        results = []
        for b in content:
            if b["type"] == "text":
                said.append(b["text"])
                print(b["text"])
            elif b["type"] == "tool_use":
                out = (ai.run_tool(b["name"], b["input"]) if b["name"] in allowed
                       else "Tool not allowed for this role")
                results.append({"type": "tool_result", "tool_use_id": b["id"], "content": out})
        if not results:
            return "\n".join(said)
        messages.append({"role": "user", "content": results})
    return "\n".join(said) + "\n(Adim siniri doldu)"

def main():
    ai.start_server()
    cfg = json.loads(CFG.read_text()) if CFG.exists() and "sec" not in sys.argv else choose()
    task = input("\nProje ne olsun? ").strip()
    if not task:
        return
    plan = agent("planlayici", cfg["planlayici"], task)
    base = f"Gorev: {task}\n\nPlan:\n{plan}"
    work = agent("kodlayici", cfg["kodlayici"], base)
    review = agent("denetci", cfg["denetci"], f"{base}\n\nKodlayici notu:\n{work}")
    if review.strip() != "ONAY":
        work = agent("kodlayici", cfg["kodlayici"], f"{base}\n\nFix these:\n{review}")
        review = agent("denetci", cfg["denetci"], base)
    report = agent("sunucu", cfg["sunucu"], f"{base}\n\nSon denetim:\n{review}")
    (ai.ROOT / "SUNUM.md").write_text(report, encoding="utf-8")
    print("\nSunum kaydedildi: SUNUM.md")

if __name__ == "__main__":
    try:
        main()
    except (KeyboardInterrupt, EOFError):
        print()
    except (OSError, ValueError, KeyError) as e:
        detail = e.read().decode(errors="replace")[:800] if hasattr(e, "read") else ""
        sys.exit(f"HATA: {e} {detail}")
EKIP_SON

proot-distro login ubuntu -- bash -c 'cat > /root/arayuz.py' <<'UI_SON'
#!/usr/bin/env python3
"""Claude Code tarzi terminal arayuzu."""
import itertools, shutil, sys, threading, urllib.error
import ai, ekip
try:
    import readline  # ok tuslari ve gecmis
except ImportError:
    pass

O, G, Y, K, B, S = "\033[38;5;208m", "\033[90m", "\033[32m", "\033[31m", "\033[1m", "\033[0m"
call0, tool0 = ai.call, ai.run_tool

def call(*a, **kw):
    stop = threading.Event()
    def spin():
        for f in itertools.cycle("✶✸✹✺✹✸"):
            print(f"\r{O}{f} Düşünüyor…{S} {G}(Ctrl+C: durdur){S}", end="", flush=True)
            if stop.wait(0.15):
                break
        print("\r\033[K", end="", flush=True)
    t = threading.Thread(target=spin, daemon=True)
    t.start()
    try:
        return call0(*a, **kw)
    finally:
        stop.set()
        t.join()

def tool(name, args):
    label = {"list_files": "Listele", "read_file": "Oku",
             "write_file": "Yaz", "run_command": "Bash"}.get(name, name)
    print(f"\n{Y}●{S} {B}{label}{S}({args.get('path') or args.get('command', '')})")
    out = tool0(name, args)
    bad = out.startswith(("Error", "User refused"))
    print(f"  {K if bad else G}⎿ {(out.splitlines() or [''])[0][:60]}{S}")
    return out

ai.call, ai.run_tool = call, tool

def banner():
    w = min(shutil.get_terminal_size().columns, 48) - 2
    print(f"{O}╭{'─' * w}╮")
    for line in ("✻ FCC Ajan Terminali", "/yardim komutlari gosterir", str(ai.ROOT)):
        print(f"│ {line[-(w - 2):]:<{w - 2}} │")
    print(f"╰{'─' * w}╯{S}")

HELP = """  /ekip      ajan ekibiyle proje yap
  /modeller  ekip modellerini yeniden sec
  /temizle   sohbeti sifirla
  /cikis     cik"""

def chat(messages, text):
    mark = len(messages)
    messages.append({"role": "user", "content": text})
    try:
        for _ in range(15):
            content = ai.call(messages)["content"]
            messages.append({"role": "assistant", "content": content})
            results = []
            for b in content:
                if b["type"] == "text":
                    print(f"\n{O}●{S} {b['text']}")
                elif b["type"] == "tool_use":
                    results.append({"type": "tool_result", "tool_use_id": b["id"],
                                    "content": ai.run_tool(b["name"], b["input"])})
            if not results:
                return
            messages.append({"role": "user", "content": results})
        print("Adim siniri doldu.")
    except KeyboardInterrupt:
        print("\nDurduruldu.")
    except urllib.error.HTTPError as e:
        print(f"{K}HATA {e.code}: {e.read().decode(errors='replace')[:800]}{S}")
    except (OSError, ValueError, KeyError) as e:
        print(f"{K}HATA: {e}{S}")
    del messages[mark:]

def main():
    ai.start_server()
    banner()
    messages = []
    while True:
        try:
            text = input(f"\n\001{O}\002>\001{S}\002 ").strip()
        except (KeyboardInterrupt, EOFError):
            break
        if text == "/cikis":
            break
        if text == "/yardim":
            print(HELP)
        elif text == "/temizle":
            messages.clear()
            print("Sohbet sifirlandi.")
        elif text in ("/ekip", "/modeller"):
            try:
                if text == "/modeller":
                    ekip.choose()
                else:
                    ekip.main()
            except SystemExit as e:
                print(e)
            except KeyboardInterrupt:
                print("\nDurduruldu.")
            except (OSError, ValueError, KeyError) as e:
                print(f"{K}HATA: {e}{S}")
        elif text:
            chat(messages, text)

if __name__ == "__main__":
    main()
UI_SON

proot-distro login ubuntu -- bash -c 'cat > /root/kur-ic.sh' <<'IC_SON'
#!/usr/bin/env bash
# Termux icindeki Ubuntu'da calistirilir.
set -euo pipefail

export PATH="$HOME/.local/bin:$PATH"
export UV_LINK_MODE=copy

apt-get update
apt-get install -y python3 curl git ca-certificates

command -v uv >/dev/null || curl -LsSf https://astral.sh/uv/install.sh | sh

uv tool install --force --python 3.14.10 \
  "git+https://github.com/Alishahryar1/free-claude-code.git"

if [ ! -f "$HOME/.fcc/.env" ]; then
read -rsp "OpenRouter API anahtarini yapistir, Enter'a bas: " KEY
echo
[ -n "$KEY" ] || { echo "Anahtar bos. Tekrar calistir."; exit 1; }

mkdir -p "$HOME/.fcc"
[ -f "$HOME/.fcc/.env" ] && cp "$HOME/.fcc/.env" "$HOME/.fcc/.env.yedek"
( umask 077
  cat > "$HOME/.fcc/.env" <<CFG
OPENROUTER_API_KEY=$KEY
MODEL=open_router/openrouter/free
FCC_OPEN_BROWSER=false
CFG
)
fi
chmod 600 "$HOME/.fcc/.env"

command -v claude >/dev/null || curl -fsSL https://claude.ai/install.sh | bash || echo "UYARI: Claude Code kurulamadi. 'ai' yine calisir."
IC_SON

proot-distro login ubuntu -- bash -c 'cat > /root/baslat.sh' <<'BASLAT_SON'
export PATH="$HOME/.local/bin:$PATH"
mkdir -p /root/proje && cd /root/proje
run() { PYTHONPATH=/root python3 "$@"; }
case "${1:-}" in
  claude) run -c 'import ai; ai.start_server()' && fcc-claude ;;
  panel) run -c 'import ai; ai.start_server(); input("Panel: http://127.0.0.1:8082/admin  (kapatmak icin Enter) ")' ;;
  *) run /root/arayuz.py ;;
esac
BASLAT_SON

proot-distro login ubuntu -- bash /root/kur-ic.sh

cat > "$PREFIX/bin/ai" <<'CMD_SON'
#!/data/data/com.termux/files/usr/bin/bash
exec proot-distro login ubuntu -- bash /root/baslat.sh "$@"
CMD_SON
chmod +x "$PREFIX/bin/ai"

echo "KURULUM BITTI. Simdi 'ai' yaz."
