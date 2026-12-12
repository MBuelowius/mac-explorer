#!/usr/bin/env python3
"""Convert the Files resource tables to localized SwiftPM resources."""

import argparse
from pathlib import Path
import xml.etree.ElementTree as ET


# Preserve regions when the source has distinct translations for them.
REGIONAL_LOCALIZATIONS = {"en-GB", "es-419", "pt-BR", "pt-PT"}
SCRIPT_LOCALIZATIONS = {"sr-Cyrl", "zh-Hans", "zh-Hant"}

MACOS_STRINGS = {
    "MacOS.AboutApplication": "About %@",
    "MacOS.AboutCredits": "Based on Files by Files Community, licensed under MIT and MPL-2.0",
    "MacOS.ApplicationName": "Mac Explorer",
    "MacOS.BringAllToFront": "Bring All to Front",
    "MacOS.Minimize": "Minimize",
    "MacOS.QuitApplication": "Quit %@",
    "MacOS.Zoom": "Zoom",
}


def localization(code):
    if code in REGIONAL_LOCALIZATIONS or code in SCRIPT_LOCALIZATIONS:
        return code
    return code.split("-", 1)[0]


def quoted(value):
    escaped = (
        value.replace("\\", "\\\\")
        .replace('"', '\\"')
        .replace("\r", "\\r")
        .replace("\n", "\\n")
        .replace("\t", "\\t")
    )
    return f'"{escaped}"'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("upstream", type=Path, help="root of the upstream Files checkout")
    args = parser.parse_args()
    source = args.upstream / "src/Files.App/Strings"
    destination = Path(__file__).resolve().parents[1] / "src/Files.App/Strings"

    inputs = sorted(source.glob("*/Resources.resw"))
    if not inputs:
        parser.error(f"no Resources.resw files found in {source}")

    tables = {}
    for path in inputs:
        code = localization(path.parent.name)
        if code in tables:
            parser.error(f"multiple resources map to {code}.lproj")
        entries = {}
        for element in ET.parse(path).findall("data"):
            key = element.attrib["name"]
            if key in entries:
                parser.error(f"duplicate key {key} in {path}")
            entries[key] = element.findtext("value", default="")
        tables[code] = entries

    if "en" not in tables:
        parser.error("the English development localization is missing")
    if MACOS_STRINGS.keys() & tables["en"].keys():
        parser.error("a Mac menu string duplicates an upstream key")
    tables["en"].update(MACOS_STRINGS)

    for code, entries in tables.items():
        folder = destination / f"{code}.lproj"
        folder.mkdir(parents=True, exist_ok=True)
        with (folder / "Resources.strings").open("w", encoding="utf-8", newline="\n") as output:
            output.write("/* Copyright (c) Files Community. Licensed under the MIT License. */\n")
            for key, value in entries.items():
                output.write(f"{quoted(key)} = {quoted(value)};\n")


if __name__ == "__main__":
    main()
