"""Capturas y controles por texto o semántica Flutter, sólo en emulator-5556."""
import argparse
import os
from pathlib import Path
import re
import subprocess
from uuid import uuid4
import xml.etree.ElementTree as ET


def adb(*args):
    sdk = os.getenv("ANDROID_HOME") or os.getenv("ANDROID_SDK_ROOT")
    exe = Path(sdk) / "platform-tools/adb" if sdk else "adb"
    return subprocess.check_output([exe, "-s", "emulator-5556", *args], timeout=30)


def nodes():
    remote = f"/data/local/tmp/fm1-{uuid4().hex}.xml"
    try:
        adb("shell", "uiautomator", "dump", remote)
        root = ET.fromstring(adb("exec-out", "cat", remote))
    finally:
        adb("shell", "rm", "-f", remote)
    for node in root.iter("node"):
        labels = [node.get(k) for k in ("text", "content-desc", "resource-id") if node.get(k)]
        if labels and node.get("enabled") != "false":
            yield labels, node.get("bounds", "")


def tap(query, index):
    def normalize(text):
        return " ".join(text.casefold().split())

    needle = normalize(query)
    if not needle:
        raise SystemExit("Falta el texto a buscar")
    exact, partial = [], []
    for labels, bounds in nodes():
        names = list(map(normalize, labels))
        if needle in names:
            exact.append(bounds)
        elif any(needle in name for name in names):
            partial.append(bounds)
    matches = exact or partial
    if not matches:
        raise SystemExit(f"No se encontró {query!r}; consulta list")
    if index is None and len(matches) > 1:
        raise SystemExit(f"{len(matches)} coincidencias; indica --index desde 1")
    index = 1 if index is None else index
    if not 1 <= index <= len(matches):
        raise SystemExit(f"Índice fuera de 1..{len(matches)}")
    bounds = matches[index - 1]
    match = re.fullmatch(r"\[(\d+),(\d+)\]\[(\d+),(\d+)\]", bounds)
    if not match:
        raise SystemExit(f"Límites inválidos: {bounds}")
    x, y, right, bottom = map(int, match.groups())
    if right <= x or bottom <= y:
        raise SystemExit(f"Elemento sin área: {bounds}")
    adb("shell", "input", "tap", str((x + right) // 2), str((y + bottom) // 2))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    commands = parser.add_subparsers(dest="action", required=True)
    commands.add_parser("list", help="listar etiquetas habilitadas y coordenadas")
    shot = commands.add_parser("shot", help="guardar la pantalla como PNG")
    shot.add_argument("png", type=Path)
    press = commands.add_parser("tap", help="pulsar por coincidencia exacta o parcial")
    press.add_argument("text")
    press.add_argument("--index", type=int, help="posición desde 1 en orden de list")
    args = parser.parse_args()
    if args.action == "shot":
        data = adb("exec-out", "screencap", "-p")
        if not data.startswith(b"\x89PNG\r\n\x1a\n"):
            raise SystemExit("screencap no devolvió un PNG")
        args.png.write_bytes(data)
    elif args.action == "list":
        for labels, bounds in nodes():
            print(bounds, " | ".join(" ".join(label.split()) for label in labels))
    else:
        tap(args.text, args.index)


if __name__ == "__main__":
    main()
