"""Subset a TTF to the given characters and write WOFF2; print metrics as JSON.

Usage: python -I font_subset.py <font.ttf> <chars.txt (UTF-8)> <out.woff2>
Vertical metrics (hhea / OS/2 / head) and advance widths are kept unchanged, so text laid
out with the subset matches the full font.
"""
import json
import sys

from fontTools import subset
from fontTools.ttLib import TTFont


def main():
    src, chars_file, out = sys.argv[1:4]
    text = open(chars_file, encoding='utf-8').read()
    font = TTFont(src, recalcTimestamp=False)  # save() would otherwise stamp head.modified = now
    cmap = font.getBestCmap()
    wanted = sorted({ord(c) for c in text})
    missing = [cp for cp in wanted if cp not in cmap]

    options = subset.Options()
    flavor = 'woff2' if out.endswith('.woff2') else None   # .ttf：NanoVG 文本测量要读 glyf/hmtx
    options.flavor = flavor
    options.layout_features = ['*']      # keep kerning / ligatures that exist
    options.name_IDs = ['*']
    options.name_languages = ['*']
    options.notdef_outline = True
    options.recalc_bounds = False        # keep head bbox (metrics) as in the source font
    options.recalc_timestamp = False
    options.hinting = False              # browsers on phones ignore TT hinting; saves space
    options.drop_tables += ['DSIG']
    subsetter = subset.Subsetter(options)
    subsetter.populate(unicodes=[cp for cp in wanted if cp in cmap])
    subsetter.subset(font)
    font.flavor = flavor
    font.save(out, reorderTables=True)

    full = TTFont(src)
    head, hhea, os2 = full['head'], full['hhea'], full['OS/2']
    name = full['name']
    print(json.dumps({
        'family': name.getDebugName(1),
        'unitsPerEm': head.unitsPerEm,
        'ascender': hhea.ascent,
        'descender': hhea.descent,
        'lineGap': hhea.lineGap,
        'typoAscender': os2.sTypoAscender,
        'typoDescender': os2.sTypoDescender,
        'typoLineGap': os2.sTypoLineGap,
        'winAscent': os2.usWinAscent,
        'winDescent': os2.usWinDescent,
        'capHeight': getattr(os2, 'sCapHeight', None),
        'xHeight': getattr(os2, 'sxHeight', None),
        'glyphsFull': len(full.getGlyphOrder()),
        'glyphs': len(font.getGlyphOrder()),
        'chars': len(wanted) - len(missing),
        'missing': ''.join(chr(cp) for cp in missing),
    }, ensure_ascii=False))


if __name__ == '__main__':
    main()
