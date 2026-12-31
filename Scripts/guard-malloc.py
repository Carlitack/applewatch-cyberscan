#!/usr/bin/env python3
"""Ajoute « Guard Malloc » aux essais d'un schéma Xcode : chaque case mémoire est suivie d'une page interdite.
Usage, sur un Mac : Scripts/guard-malloc.py chemin.xcscheme"""
import sys
import xml.etree.ElementTree as E
t = E.parse(sys.argv[1])
for name in ("TestAction", "LaunchAction"):
    a = t.getroot().find(name)
    o = a.find("AdditionalOptions")
    if o is None: o = E.SubElement(a, "AdditionalOptions")
    for k, v in {"DYLD_INSERT_LIBRARIES": "/usr/lib/libgmalloc.dylib", "MallocScribble": ""}.items(): E.SubElement(o, "AdditionalOption", key=k, value=v, isEnabled="YES")
t.write(sys.argv[1], encoding="UTF-8", xml_declaration=True)
