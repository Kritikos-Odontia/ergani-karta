#!/usr/bin/env python3
"""estate-ci — the estate's minimal real `ci` for a repository with no tests of its own (estate-standard, 2/12).
Copied into each enrolled repository as .github/estate-ci.py by `estate-rules files`; its source is atlas
scripts/gh-app/estate-standard/estate-ci.py (a test there keeps SHAPES equal to scripts/gh-app/secret_shapes.py).

Two checks over every tracked file, never an always-green stub:
  1. credential shapes (the same shapes the outgoing check uses): place and kind printed, never the value;
     a FAKE test value may carry the words `secret-shapes: fixture` on its line.
  2. syntax by language: Python parses, JSON parses (comments and trailing commas allowed), YAML composes (any tag), shell scripts pass `bash -n`, plain
     JavaScript passes `node --check`. A language whose checker is absent on the runner is named as skipped.
     A file under a directory named `testdata` (Go's convention for test inputs, which may be broken ON PURPOSE) is
     scanned for shapes but not parsed (J-O1 2/12: odontia-support's invalid-empty.json, invalid-trailing-data.json).
The log carries checker, file NUMBER and line only: never source text, never a checker's own message (it may quote the
line), never a file name (review BLOCK keys on paros-sarakiniko-hotel#5 and atlas#307). `git ls-files | sed -n Np` names
file #N on your own machine.
Exit 0 clean · 1 a finding. Standard library only (YAML: PyYAML when the runner has it).
"""
import ast
import warnings
import json
import re
import shutil
import subprocess
import sys

FIXTURE = 'secret-shapes: fixture'
SHAPES = [
    ('github-token', re.compile(r'\b(?:gh[pousr]_[A-Za-z0-9]{36,}|github_pat_[A-Za-z0-9_]{60,})\b')),
    ('private-key', re.compile(r'-----BEGIN (?:[A-Z]+ )?PRIVATE KEY-----')),
    ('aws-access-key', re.compile(r'\b(?:AKIA|ASIA)[0-9A-Z]{16}\b')),
    ('slack-token', re.compile(r'\bxox[abposr]-[A-Za-z0-9-]{10,}\b')),
    ('stripe-live-key', re.compile(r'\b(?:sk|rk)_live_[A-Za-z0-9]{20,}\b')),
    ('anthropic-key', re.compile(r'\bsk-ant-[A-Za-z0-9_-]{30,}')),
    ('openai-key', re.compile(r'\bsk-(?:proj-)?[A-Za-z0-9_-]{40,}')),
    ('google-api-key', re.compile(r'\bAIza[0-9A-Za-z_-]{35}\b')),
    ('jwt', re.compile(r'\beyJ[A-Za-z0-9_-]{10,}\.eyJ[A-Za-z0-9_-]{10,}\.[A-Za-z0-9_-]{10,}')),
    ('assigned-secret', re.compile(r'''(?i)\b(?:password|passwd|secret|api[_-]?key|access[_-]?token|auth[_-]?token)\b["']?\s*[:=]\s*["']'''
                                   r'''(?=[^"'\s]*[0-9])(?=[^"'\s]*[A-Za-z])[^"'\s$<{]{16,}["']''')),
]
SHELL = re.compile(rb'#!\s*\S*/(?:env\s+(?:-\S+\s+)*)?(?:ba)?sh[ \t]*(?:\n|-|$)')   # a bash/sh script by its first line
TEMPLATES = ('.j2', '.jinja', '.tmpl', '.tpl', '.erb')           # templated text: not shell until rendered
MAX = 5 * 1024 * 1024                       # larger files are data, not code: scanned for shapes, not parsed for syntax


def shapes(text):
    for n, line in enumerate(text.splitlines(), 1):
        if FIXTURE in line:
            continue
        for kind, rx in SHAPES:
            if rx.search(line):
                yield n, kind
                break


LINE = re.compile(r':\s*line (\d+):|:(\d+)\b')


def jsonc(text):
    """JSON with comments and trailing commas (tsconfig, VS Code, Tailscale HuJSON) as plain JSON: comments become spaces
    (newlines kept, so a line number still points at the file's own line), a comma before } or ] is dropped."""
    out, i, n, in_str = [], 0, len(text), False
    while i < n:
        c = text[i]
        if in_str:
            out.append(c)
            if c == '\\' and i + 1 < n:
                out.append(text[i + 1])
                i += 1
            elif c == '"':
                in_str = False
        elif c == '"':
            in_str = True
            out.append(c)
        elif text.startswith('//', i):
            j = text.find('\n', i)
            j = n if j < 0 else j
            out.append(' ' * (j - i))
            i = j - 1
        elif text.startswith('/*', i):
            j = text.find('*/', i + 2)
            j = n if j < 0 else j + 2
            out.append(''.join(ch if ch == '\n' else ' ' for ch in text[i:j]))
            i = j - 1
        else:
            out.append(c)
        i += 1
    return re.sub(r',(\s*[}\]])', r' \1', ''.join(out))


def tool_line(stderr):
    """The line number in a checker's own message; its TEXT is never shown (it may quote the source line)."""
    m = LINE.search(stderr or '')
    return int(m.group(1) or m.group(2)) if m else None


def syntax(path, data, tools):
    """None when fine or not checked here, else (checker, line or None). Never a message, never source text: a tool's
    own message may quote the offending line, and that line may hold a value the shape scan cannot know (review BLOCK
    keys on paros-sarakiniko-hotel#5)."""
    if path.endswith('.py'):
        try:
            ast.parse(data, path)
        except (SyntaxError, ValueError) as exc:
            return 'Python', getattr(exc, 'lineno', None)
    elif path.endswith(('.json', '.jsonc', '.hujson')):
        text = data.decode('utf-8-sig', 'replace')
        try:
            json.loads(text)
        except ValueError:
            try:
                json.loads(jsonc(text))          # JSON with comments / trailing commas is accepted as such
            except ValueError as exc:
                return 'JSON', getattr(exc, 'lineno', None)
    elif path.endswith(('.yml', '.yaml')) and tools.get('yaml'):
        yaml = tools['yaml']
        try:
            for _ in yaml.compose_all(data, Loader=yaml.SafeLoader):   # nodes only: any tag (!secret, !Ref) is fine
                pass
        except Exception as exc:               # PyYAML's YAMLError family
            mark = getattr(exc, 'problem_mark', None)
            return 'YAML', mark.line + 1 if mark else None
    elif path.endswith(('.sh', '.bash')) or (SHELL.match(data) and not path.endswith(TEMPLATES)):
        r = subprocess.run(['bash', '-n', path], capture_output=True, text=True)
        if r.returncode:
            return 'shell (bash -n)', tool_line(r.stderr)
    elif path.endswith(('.js', '.mjs', '.cjs')) and tools.get('node') and '.min.' not in path:
        r = subprocess.run([tools['node'], '--check', path], capture_output=True, text=True)
        if r.returncode:
            return 'JavaScript (node --check)', tool_line(r.stderr.split('\n', 1)[0])
    return None


def main():
    warnings.simplefilter('ignore')            # a SyntaxWarning (e.g. an odd escape) is not a finding
    files = [f for f in subprocess.run(['git', 'ls-files', '-z'], capture_output=True, check=True).stdout.decode(
        'utf-8', 'replace').split('\0') if f]
    tools = {'node': shutil.which('node')}
    try:
        import yaml
        tools['yaml'] = yaml
    except ImportError:
        tools['yaml'] = None
    bad = checked = 0
    for i, path in enumerate(files, 1):
        # a file is named by its place in `git ls-files` only, never by its name: a name may hold a value no shape
        # catches (review BLOCK keys on atlas#307: a token after an underscore escapes the word boundary)
        label = f'tracked file #{i} (`git ls-files | sed -n {i}p`)'

        def error(text, line=None):
            print(f'::error line={line}::{text}' if line else f'::error::{text}')
        if any(True for _ in shapes(path)):
            error(f'{label}: its NAME has a credential shape')
            bad += 1
        try:
            with open(path, 'rb') as f:
                data = f.read()                 # whole file: the shape scan has no size limit
        except (OSError, IsADirectoryError):
            continue                            # a tracked link elsewhere, or a submodule
        if b'\0' in data[:8192]:
            continue                            # binary
        for n, kind in shapes(data.decode('utf-8', 'replace')):
            error(f'{label}: a credential shape ({kind}) at line {n}; value not shown. A FAKE test value may carry the '
                  f'words «{FIXTURE}» on its line', n)
            bad += 1
        if len(data) > MAX or 'testdata' in path.split('/')[:-1]:
            continue                            # data, or a test input broken on purpose: scanned for shapes, not parsed
        checked += 1
        found = syntax(path, data, tools)
        if found:
            checker, line = found
            error(f'{label}: does not pass the {checker} syntax check' + (f' at line {line}' if line else '')
                  + " (the checker's own message is not shown: it may quote the line)", line)
            bad += 1
    skipped = [name for name, have in (('YAML (no PyYAML)', tools['yaml']), ('JavaScript (no node)', tools['node']))
               if not have]
    print(f'estate-ci: {len(files)} tracked files, {checked} checked, {bad} finding(s)'
          + (f'; not checked: {", ".join(skipped)}' if skipped else ''))
    return 1 if bad else 0


if __name__ == '__main__':
    sys.exit(main())
