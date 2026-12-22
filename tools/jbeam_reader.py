# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (c) 2026 Sillyw0rld
"""Read the JSON/SJSON subset used by native part files, without rewriting it.

JBeam permits omitted commas between values. Comments, strings and numeric
literals are tokenized, so strings containing brackets/URLs are never repaired
by regular-expression substitution. Unknown bare values fail closed.
"""
import json
import re

NUMBER = r'-?(?:0|[1-9]\d*)(?:\.\d*)?(?:[eE][+-]?\d+)?'
TOKEN = re.compile(r'\s+|//[^\n]*|/\*.*?\*/|"(?:[^"\\]|\\.)*"|' + NUMBER +
                   r'|true\b|false\b|null\b|[{}\[\]:,]', re.S)

PERMISSIVE_TOKEN = re.compile(TOKEN.pattern.replace(
    NUMBER, r'[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?'), re.S)


def loads(source, *, permissive=False):
    if isinstance(source, bytes):
        source = source.decode('utf-8-sig')
    tokenizer = PERMISSIVE_TOKEN if permissive else TOKEN
    tokens, pos = [], 0
    while pos < len(source):
        match = tokenizer.match(source, pos)
        if not match:
            raise ValueError(f'Unsupported JBeam token at character {pos}: {source[pos:pos+30]!r}')
        token = match[0]
        if (not token.isspace() and not token.startswith(('//', '/*'))
                and not (permissive and token == ',')):
            tokens.append(token)
        pos = match.end()
    index = 0

    def peek():
        return tokens[index] if index < len(tokens) else None

    def take(expected=None):
        nonlocal index
        value = peek()
        if value is None or expected is not None and value != expected:
            raise ValueError(f'Expected {expected or "value"}, got {value!r} at token {index}')
        index += 1
        return value

    def value():
        token = peek()
        if token == '{':
            take('{'); result = {}
            while peek() != '}':
                key = take()
                if not key.startswith('"'):
                    raise ValueError(f'Object key must be quoted at token {index}: {tokens[max(0,index-5):index+5]!r}')
                key = json.loads(key)
                take(':')
                if key in result and not permissive:
                    raise ValueError('Duplicate JBeam key: ' + key)
                result[key] = value()
                while peek() == ',':
                    take(',')
            take('}'); return result
        if token == '[':
            take('['); result = []
            while peek() != ']':
                result.append(value())
                while peek() == ',':
                    take(',')
            take(']'); return result
        token = take()
        try:
            # SJSON accepts 1. and 1.e2. Normalize only the numeric token;
            # strings, comments and expression literals remain untouched.
            normalized = re.sub(r'\.(?=[eE]|$)', '.0', token) if not token.startswith('"') else token
            return json.loads(normalized)
        except ValueError as exc:
            if permissive and token[0] in '+-.0123456789':
                return float(token)
            raise ValueError('Invalid JBeam value ' + token) from exc

    result = value()
    if index != len(tokens):
        raise ValueError('Trailing JBeam tokens')
    return result
