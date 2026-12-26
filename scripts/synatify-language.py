"""Include Synatify's strings in all settings tables, falling back to English outside Vietnamese."""
import re
import json
from pathlib import Path
additions=json.loads(Path(__file__).with_name('synatify-vi.json').read_text(encoding='utf-8'))
for p in Path('tweak/Sources/Core/Languages').glob('*.m'):
    s=p.read_text(encoding='utf-8')
    existing=set(re.findall(r'^    "((?:[^"\\]|\\.)*)", "',s,re.M))
    pos=s.rindex('    0,')
    rows=''.join('    "' + key + '", "' + (value if p.stem=='vi' else key) + '",\n'
                 for key,value in additions.items() if key not in existing)
    if rows:
        p.write_text(s[:pos]+rows+s[pos:],encoding='utf-8')
