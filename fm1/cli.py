import argparse
from datetime import datetime
import os
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory

import mido

from .device import capture
from .loop import decode
from .music import midi, synthesize


def save(path, data):
    # Publicar solo el archivo completo, sin reemplazar una copia anterior.
    path.parent.mkdir(parents=True, exist_ok=True)
    with TemporaryDirectory(dir=path.parent) as directory:
        staging = Path(directory) / "data"
        with staging.open("xb") as temp:
            temp.write(data)
            temp.flush()
            os.fsync(temp.fileno())
        os.link(staging, path)
    print(f"Guardado: {path}")


def main(argv=None):
    parser = argparse.ArgumentParser(description="FM-1 con H1 · Copia del bucle activo por USB-MIDI")
    commands = parser.add_subparsers(dest="command", required=True)
    commands.add_parser("ports", help="listar puertos MIDI")
    backup = commands.add_parser("backup", help="descargar el bucle activo en SysEx")
    backup.add_argument("--port", required=True, help="nombre o fragmento único del puerto MIDI")
    backup.add_argument("output", nargs="?", type=Path, help="destino .syx (por defecto en backups/)")
    for name, help_text in [("inspect", "inspeccionar una copia"), ("export", "crear un MIDI o WAV"),
                            ("play", "escuchar con TiMidity++")]:
        cmd = commands.add_parser(name, help=help_text)
        cmd.add_argument("source", type=Path, help="archivo .syx")
        if name == "export":
            cmd.add_argument("output", type=Path, help="destino .mid o .wav")
    args = parser.parse_args(argv)
    try:
        if args.command == "ports":
            for label, names in [("Entrada", mido.get_input_names()), ("Salida", mido.get_output_names())]:
                for name in names:
                    print(f"{label}: {name}")
            return 0
        if args.command == "backup":
            path = args.output or Path(datetime.now().strftime("backups/h1-%Y%m%d-%H%M%S.syx"))
            if path.suffix.lower() != ".syx":
                parser.error("La copia debe tener extensión .syx")
            raw = capture(args.port)
            loop = decode(raw)
            save(path, raw)
            print("CRC-32 correcto. Solo bucle: no incluye el patrón STEP ni el arreglo SONG.")
        else:
            loop = decode(args.source.read_bytes())
        if args.command == "export":
            suffix = args.output.suffix.lower()
            if suffix not in (".mid", ".wav"):
                parser.error("Elige un destino .mid o .wav")
            save(args.output, midi(loop) if suffix == ".mid" else synthesize(loop))
        elif args.command == "play":
            synthesize(loop, play=True)
        else:
            print(*loop.describe(), sep="\n")
        return 0
    except FileExistsError:
        print("Error: el destino ya existe. Elige otro nombre.", file=sys.stderr)
    except (OSError, ValueError, RuntimeError, subprocess.CalledProcessError) as exc:
        print(f"Error: {exc}", file=sys.stderr)
    return 1
