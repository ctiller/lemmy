#!/usr/bin/env python3
"""Maintenance-only grammar image generation; JSON from build/grammar-source.

Writes Lemmy source to stdout. Normal builds use the checked-in image and
require no Python. The recognizer itself is implemented in parser.lemmy1.
"""
import json
import sys
import textwrap
G = json.load(sys.stdin)
cats = 'ident path arch_op ssa_name sym_name meta_name symbol_lit hash_pin int_lit float_lit str_lit op_tok newline line_break'.split()
entries = {name: i + 1 for i, name in enumerate(G)}
rows = [(0, 0, 0, 0)] + [None] * len(G)
words = bytearray()
spellings = {}
word_sets = {}
cache = {}

def word(s):
    if s not in spellings:
        b = s.encode()
        spellings[s] = (len(words), len(b))
        words.extend(b)
    return spellings[s]

def add(row):
    if row in cache:
        return cache[row]
    i = len(rows)
    rows.append(row)
    cache[row] = i
    return i

def textop(op, s, end):
    a, b = word(s)
    return add((op, a, b, end))

def emit(r, end):
    tag = r[0].removeprefix('RuleExpr.')
    if tag == 'Eps':
        return end
    if tag == 'Kw':
        return textop(1, r[1], end)
    if tag == 'StrEq':
        return textop(2, r[1], end)
    if tag == 'TokCat':
        return add((3, cats.index(r[1]), 0, end))
    if tag == 'Ref':
        return add((7, entries[r[1]], 0, end))
    if tag == 'KwIn':
        branches = []
        for i in range(0, len(r[1]), 31):
            group = tuple(r[1][i:i + 31])
            if group not in word_sets:
                word_sets[group] = len(words)
                for spelling in group:
                    encoded = spelling.encode()
                    if not 1 <= len(encoded) <= 255:
                        raise ValueError('keyword set member length')
                    words.append(len(encoded))
                    words.extend(encoded)
            branches.append(add((3, 16 + word_sets[group], len(group), end)))
        out = branches[-1]
        for branch in reversed(branches[:-1]):
            out = add((6, branch, 0, out))
        return out
    if tag == 'NotKw':
        out = emit(r[2], end)
        for w in reversed(r[1]):
            out = textop(4, w, out)
        return out
    if tag == 'BodyBlock':
        out = emit(r[1], textop(1, '}', end))
        out = textop(1, '{', out)
        return add((5, 0, 0, out))
    if tag == 'Seq':
        out = end
        for x in reversed(r[1]):
            out = emit(x, out)
        return out
    if tag == 'Alt':
        # Factor identical sequence prefixes without selecting a derivation.
        # A (B | C) retains the same endpoints as (A B | A C), including
        # nullable and recursive A. Sharing avoids repeated work records.
        groups = {}
        for branch in r[1]:
            seq = branch[1] if branch[0] == 'RuleExpr.Seq' else [branch]
            head, tail = seq[0], seq[1:]
            key = json.dumps(head, ensure_ascii=False)
            groups.setdefault(key, (head, []))[1].append(tail)
        branches = []
        for head, tails in groups.values():
            if len(tails) == 1:
                seq = [head] + tails[0]
                branches.append(seq[0] if len(seq) == 1 else ['RuleExpr.Seq', seq])
            else:
                choices = [(['RuleExpr.Seq', tail] if len(tail) > 1 else
                            tail[0] if tail else ['RuleExpr.Eps']) for tail in tails]
                # Identical non-sequences share the one head directly.
                if all(not tail for tail in tails):
                    branches.append(head)
                else:
                    branches.append(['RuleExpr.Seq', [head, ['RuleExpr.Alt', choices]]])
        alts = [emit(x, end) for x in branches]
        out = alts[-1]
        for x in reversed(alts[:-1]):
            if x != out:
                out = add((6, x, 0, out))
        return out
    if tag == 'Opt':
        return add((6, end, 0, emit(r[1], end)))
    if tag == 'Star':
        i = len(rows)
        rows.append(None)
        inner = emit(r[1], i)
        rows[i] = (6, end, 0, inner)
        return i
    if tag == 'Plus':
        return emit(r[1], emit(['RuleExpr.Star', r[1]], end))
    if tag == 'SepBy':
        out = emit(r[1], emit(['RuleExpr.Star', ['RuleExpr.Seq', [['RuleExpr.Kw', r[2]], r[1]]]], end))
        return add((6, end, 0, out)) if r[3] else out
    raise ValueError(r)
for name, r in G.items():
    rows[entries[name]] = (8, 0, 0, emit(r, 0))

def show(r):
    tag = r[0].split('.')[-1]
    if tag == 'Eps':
        return 'epsilon'
    if tag in ('Kw', 'StrEq'):
        return ('string ' if tag == 'StrEq' else '') + json.dumps(r[1], ensure_ascii=False)
    if tag == 'TokCat':
        return '<' + r[1] + '>'
    if tag == 'Ref':
        return r[1]
    if tag == 'KwIn':
        return '(' + ' | '.join((json.dumps(x, ensure_ascii=False) for x in r[1])) + ')'
    if tag in ('Seq', 'Alt'):
        return '(' + (' ' if tag == 'Seq' else ' | ').join((show(x) for x in r[1])) + ')'
    if tag in ('Opt', 'Star', 'Plus'):
        return '(' + show(r[1]) + ')' + {'Opt': '?', 'Star': '*', 'Plus': '+'}[tag]
    if tag == 'BodyBlock':
        return 'body(' + show(r[1]) + ')'
    if tag == 'NotKw':
        return 'except(' + ','.join((json.dumps(x, ensure_ascii=False) for x in r[1])) + ') ' + show(r[2])
    if tag == 'SepBy':
        return 'list' + ('0' if r[3] else '1') + '(' + show(r[1]) + ', ' + json.dumps(r[2]) + ')'
out = ['; Grammar instruction image for parser.lemmy1, transcribed from the shared', '; lemmy_grammar productions. Regenerate with bootstrap/grammar-image.py.', '; IDs are internal, with zero the return state.', '; Alternatives retain all endpoints; this image assigns no operator precedence.', '; The readable production inventory below describes the same instruction graph.', '']
for name, r in G.items():
    out += ['; ' + line for line in textwrap.wrap(f'{entries[name]} {name} := {show(r)}', width=100, break_long_words=False, break_on_hyphens=False)]


# Remove temporary entry jumps; the runtime has only eight opcodes.
def resolve(pc):
    seen = set()
    while rows[pc][0] == 8:
        if pc in seen:
            raise ValueError('cyclic entry jumps')
        seen.add(pc)
        pc = rows[pc][3]
    return pc
packed = bytearray()
for op, a, b, nxt in rows:
    if op == 8:
        op, a, b, nxt = (0, 0, 0, 0)
    elif op in (6, 7):
        a = resolve(a)
    if op:
        nxt = resolve(nxt)
    if not (0 <= op < 8 and 0 <= a < 4096 and (0 <= b < 32) and (0 <= nxt < 4096)):
        raise ValueError('grammar exceeds packed instruction fields')
    packed.extend((op | a << 3 | b << 15 | nxt << 20).to_bytes(4, 'little'))
if len(rows) > 4096:
    raise ValueError('grammar exceeds instruction count')

def literal(data):
    return '"' + ''.join((chr(b) if 32 <= b < 127 and b not in (34, 92) else f'\\x{b:02x}' for b in data)) + '"'
out += ['', '; Instructions pack (op:3,a:12,b:5,next:12) into four little-endian bytes.', f'global @grammar.code : [{len(packed)} × i8] const = ' + literal(packed), '', f'global @grammar.words : [{len(words)} × i8] const = ' + literal(words)]
out += ['', 'fn @grammar.image() → (ptr, iptr, ptr, iptr) {', 'e:', '  %code = addr @grammar.code', '  %words = addr @grammar.words', f'  return(%code, {len(rows)}, %words, {len(words)})', '}']
namebytes = bytearray()
names = []
for name, id in entries.items():
    names.append((len(namebytes), len(name), resolve(id)))
    namebytes.extend(name.encode())
out += ['', f'global @grammar.names : [{len(namebytes)} × i8] const = [']
for i in range(0, len(namebytes), 24):
    out += ['  ' + ','.join(map(str, namebytes[i:i + 24])) + (',' if i + 24 < len(namebytes) else '')]
out += [']', '', f'global @grammar.entries : [{len(names)} × {{iptr, iptr, iptr}}] const = [']
for i, ((off, size, id), name) in enumerate(zip(names, entries)):
    out += ['  {' + ','.join(map(str, (off, size, id))) + '}' + (',' if i + 1 < len(names) else '') + ' ; ' + name]
out += [']', '', 'fn @grammar.find(%name : ptr, %length : iptr) → (iptr) {', 'e:', '  %names = addr @grammar.names', '  %entries = addr @grammar.entries', '  slot %cursor : iptr = 0', '  while true {', '    %id = load iptr, %cursor', f'    if (%id == {len(names)}) {{ return(0) }}', '    %row = elemptr [1 × {iptr, iptr, iptr}], %entries, %id', '    %op = fieldptr {iptr, iptr, iptr}, %row, 0', '    %lp = fieldptr {iptr, iptr, iptr}, %row, 1', '    %ep = fieldptr {iptr, iptr, iptr}, %row, 2', '    %offset = load iptr, %op', '    %size = load iptr, %lp', '    if (%size == %length) {', '      %word = ptradd %names, %offset', '      %same = call @lex.prefix(%name, %length, 0, %word, %size)', '      if %same {', '        %entry = load iptr, %ep', '        return(%entry)', '      }', '    }', '    *%cursor = (%id + 1)', '  }', '}']
sys.stdout.write('\n'.join(out) + '\n')
