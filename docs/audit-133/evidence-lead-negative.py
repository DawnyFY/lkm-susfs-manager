import hashlib, importlib.util, json, pathlib, tempfile, zipfile
root = pathlib.Path('/mnt/d/aimod/ksu-audit/release-repo')
p = root/'tools/check_license_compliance.py'
spec = importlib.util.spec_from_file_location('license_gate', p)
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
data = b'non-executable synthetic audit fixture'
digest = hashlib.sha256(data).hexdigest()
base = {'LICENSE': 'GNU GENERAL PUBLIC LICENSE Version 3', 'LICENSE-GPL-2.0': 'Version 2', 'LICENSE-AGPL-3.0': 'synthetic fixture', 'NOTICE': 'GPL-3.0-only layered', 'module.prop': 'author=inforcqb sidex15'}
results = []
with tempfile.TemporaryDirectory() as td:
    for label, assets, member in [('control_exact', {'lib/fork/a.ko': digest}, 'lib/fork/a.ko'), ('unregistered_binary', {}, 'lib/fork/rogue.ko'), ('wrong_prefix', {'lib/fork/a.ko': digest}, 'other/lib/fork/a.ko'), ('control_bad_digest', {'lib/fork/a.ko': '0'*64}, 'lib/fork/a.ko')]:
        path = pathlib.Path(td)/(label+'.zip')
        with zipfile.ZipFile(path, 'w') as z:
            for name, text in base.items(): z.writestr(name, text)
            z.writestr('provenance.json', json.dumps({'license': 'GPL-3.0-only', 'assets_sha256': assets}))
            z.writestr(member, data)
        gaps = m.check(path)
        results.append({'case': label, 'gaps': gaps})
assert not results[0]['gaps'] and results[3]['gaps']
assert not results[1]['gaps'] and not results[2]['gaps']
print(json.dumps({'checker_sha256': hashlib.sha256(p.read_bytes()).hexdigest(), 'result': 'two gate gaps independently reproduced; controls behave as expected', 'cases': results}, ensure_ascii=False, indent=2))
