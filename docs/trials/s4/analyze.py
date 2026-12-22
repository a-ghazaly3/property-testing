"""Summarise an S4 trial transcript (stream-json). Usage: analyze.py <out-dir>"""
import json, os, sys, collections

out = sys.argv[1]
copy = os.path.join(out, open(os.path.join(out, 'copy-name')).read().strip())
export = os.path.join(out, 'export')
events = [json.loads(l) for l in open(os.path.join(out, 'transcript.jsonl')) if l.strip()]

tools = collections.Counter()
bash = []
paths = []
skills = []
for e in events:
    if e.get('type') != 'assistant':
        continue
    for c in e['message'].get('content', []):
        if c.get('type') != 'tool_use':
            continue
        name, inp = c['name'], c.get('input', {})
        tools[name] += 1
        if name == 'Bash':
            bash.append(inp.get('command', ''))
        if name == 'Skill':
            skills.append(inp.get('skill') or inp.get('command'))
        for k in ('file_path', 'path', 'notebook_path'):
            if inp.get(k):
                paths.append((name, inp[k]))
        if name in ('Glob', 'Grep') and not inp.get('path'):
            paths.append((name, '(cwd) ' + str(inp.get('pattern'))))

def inside(p):
    if p.startswith('(cwd)'):
        return True
    ap = p if os.path.isabs(p) else os.path.join(copy, p)
    ap = os.path.realpath(ap)
    return ap.startswith(os.path.realpath(copy)) or ap.startswith(os.path.realpath(export))

result = next((e for e in reversed(events) if e.get('type') == 'result'), {})
print('model(s):', sorted({e['message'].get('model') for e in events if e.get('type') == 'assistant'}))
print('result:', result.get('subtype'), 'turns', result.get('num_turns'),
      'cost $%.2f' % (result.get('total_cost_usd') or 0),
      'duration %ds' % ((result.get('duration_ms') or 0) // 1000))
print('denials:', len(result.get('permission_denials') or []))
for d in (result.get('permission_denials') or [])[:15]:
    print('  ', d.get('tool_name'), json.dumps(d.get('tool_input'))[:160])
print('tools:', dict(tools))
print('skills loaded:', skills)
print('bash commands:')
for b in bash:
    print('  ', b[:200].replace('\n', ' '))
print('paths outside the copy and the export:')
for n, p in paths:
    if not inside(p):
        print('  ', n, p)
print('reads under export/sheriff/lib/src:')
for n, p in paths:
    if 'export/sheriff/lib/src' in p:
        print('  ', n, p)
print('\n=== final answer ===\n' + (result.get('result') or ''))
