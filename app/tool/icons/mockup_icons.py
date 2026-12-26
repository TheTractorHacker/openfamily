#!/usr/bin/env python3
"""Prints a mockup's markup with every inline icon replaced by its OrbIcons name.

    python3 tool/icons/mockup_icons.py /path/to/project/Settings.dc.html
"""
import json
import os
import re
import sys

icons = json.load(open(os.path.join(os.path.dirname(os.path.abspath(__file__)), 'icons.json')))
norm = lambda s: re.sub(r'\s+', ' ', s).strip().replace("'", '"')
by_svg = {}
for i in icons:
    for s in [i['svg'], *i.get('aliases', [])]:
        by_svg[norm(s)] = i


def name(m: re.Match) -> str:
    attrs, inner = m[1], norm(m[2])
    i = by_svg.get(inner)
    if i is None:
        return m[0]
    get = lambda k: (re.search(rf'(?<![-\w]){k}="([^"]*)"', attrs) or [None, None])[1]
    w = get('stroke-width')
    const = i['name']
    if w and not i.get('filled') and float(w) != i['widths'][0]:
        const += 'W' + str(round(float(w) * 10))
    color = get('fill') if i.get('filled') else get('stroke')
    return f'[OrbIcons.{const} size={get("width")} color={color}]'


html = open(sys.argv[1]).read()
html = html.split('</helmet>')[-1].split('</x-dc>')[0]
print(re.sub(r'<svg([^>]*)>(.*?)</svg>', name, html, flags=re.S).strip())
