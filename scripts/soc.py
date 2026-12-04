"""Build a searchable SQLite case and portable timeline from one verified lab run."""
import argparse
import json
import os
from datetime import datetime
from html import escape
from pathlib import Path
import re
import sqlite3

def build(src, database, page, evidence_base=None):
    base = evidence_base.rstrip('/') if evidence_base else Path(os.path.relpath(src, page.parent)).as_posix()
    def link(file, num):
        anchor = f'#L{num}' if evidence_base else ''
        return escape(f'{base}/{file}{anchor}', quote=True)
    sources = {}
    def lines(name):
        if name not in sources:
            sources[name] = (src / name).read_text(errors="replace").splitlines()
        return sources[name]
    def find(name, pattern, last=False):
        matches = [(name, i, s) for i, s in enumerate(lines(name), 1) if re.search(pattern, s)]
        if not matches:
            raise ValueError(f"Missing evidence in {name}: {pattern}")
        return matches[-1 if last else 0]
    def webtime(record):
        return datetime.strptime(re.search(r'\[(.*?)\]', record[2])[1], '%d/%b/%Y %H:%M:%S').isoformat()
    def snorttime(record):
        # A validated year comes from the ISO timestamp recorded by the client.
        return datetime.strptime(year + '/' + record[2].split()[0], '%Y/%m/%d-%H:%M:%S.%f').isoformat()
    done = find('ips-client-finished.txt', r'^\d{4}-')
    year = done[2][:4]
    dns = find('soc-dns.txt', r'A\? intranet\.office\.test')
    dns_id = re.search(r': (\d+)\+ A\?', dns[2])[1]
    reply = find('soc-dns.txt', rf': {dns_id}\* .* A 10\.10\.20\.10 ')
    ids = find('ids.log', r'\[1:1000001:1\]')
    block = find('ips-event.txt', r'\[block\].*\[1:1000002:1\].*10\.10\.10\.10:47001')
    admin = find('server.log', r'GET /lab-admin HTTP/1\.1" 200')
    guide = find('server.log', r'GET /help/lab-admin-guide HTTP/1\.1" 200', last=True)
    timeout = find('ips-client.txt', r'curl exit=28')
    handshake = find('ips-server-trace.txt', r'10\.10\.20\.10\.80 > 10\.10\.10\.10\.47001: Flags \[S\.\]')
    guide_packet = find('ips-server-trace.txt', r'47002 .*GET /help/lab-admin-guide')
    if any('GET /lab-admin HTTP/' in line for line in lines('ips-server-trace.txt')):
        raise ValueError('Inline admin GET reached server')
    if sum('GET /lab-admin HTTP/' in line for line in lines('server.log')) != 1:
        raise ValueError('Unexpected number of successful admin requests')
    events = [
        (dns[2][:26].replace(' ', 'T'), 'DNS', 'Employee resolves the intranet', 'The query and reply share a DNS transaction ID. The answer is 10.10.20.10.', [dns, reply]),
        (snorttime(ids), 'Passive IDS', 'Snort detects the admin path', 'The passive alert and the server’s 200 response establish the baseline. The server log has one-second precision.', [ids, admin,find('ids-client.txt','^200$')]),
        (snorttime(block), 'Inline IPS', 'The same path triggers a block', 'Source port 47001 ties the Snort verdict to the TCP handshake visible at the web server. The inline capture contains no admin GET.', [block,handshake]),
        (done[2].removesuffix('Z'), 'Client', 'The blocked request times out', 'curl received zero response bytes and exited with code 28. This timestamp was recorded immediately after curl returned.', [find('ips-client.txt','timed out'),timeout,done]),
        (webtime(guide), 'Web server', 'The help guide still loads', 'A fresh connection from port 47002 carried the guide request. The server logged it and the client received HTTP 200.', [guide_packet,guide,find('ips-guide.txt','^200$')])
    ]
    rows=[]
    for file in ['soc-dns.txt','ids.log','ips-event.txt','server.log','ips-client.txt','ips-client-finished.txt','ips-server-trace.txt','ips-guide.txt','ids-client.txt']:
        for i,line in enumerate(lines(file),1):
            if file=='ids.log' and '[1:1000001:1]' not in line: continue
            if file=='ips-server-trace.txt' and not re.match(r'\d\d:\d\d:\d\d',line): continue
            if line.strip(): rows.append((file,i,line))
    with sqlite3.connect(database) as db:
        db.execute('CREATE VIRTUAL TABLE IF NOT EXISTS records USING fts5(source, line UNINDEXED, raw)')
        db.execute("DELETE FROM records WHERE source != 'windows-signins.json'")
        db.executemany('INSERT INTO records VALUES(?,?,?)',rows)
    cards=[]
    for time,source,title,summary,refs in events:
        details=[]
        for file,num,raw in refs:
            details.append(f'<p><a href="{link(file,num)}">{file} · line {num}</a></p><pre>{escape(raw)}</pre>')
        cards.append(f'<details><summary><time>{escape(time.split("T")[1])}</time><span><small>{source}</small><strong>{title}</strong></span></summary><div class="proof"><p>{summary}</p>{"".join(details)}</div></details>')
    template=Path(__file__).with_name('timeline.html').read_text()
    records = []
    for name, num, raw in rows:
        href = link(name,num)
        records.append(f'<li><a href="{href}">{name} · line {num}</a><pre>{escape(raw)}</pre></li>')
    html=template.replace('<!-- EVENTS -->','\n'.join(cards)).replace('<!-- RECORDS -->','\n'.join(records)).replace('CASE_DATE',escape(done[2][:10])).replace('RECORD_COUNT',str(len(rows)))
    page.write_text(html)
    print(f'{len(rows)} searchable records; {len(cards)} clickable findings.')

def import_windows(path, database):
    """Import only the allowlisted fields from the dedicated guest exercise."""
    rows = json.loads(path.read_text(encoding='utf-8-sig'))
    if not isinstance(rows, list) or [r['EventId'] for r in rows] != [4625, 4625, 4624]:
        raise ValueError('Expected two failed logons followed by one success')
    ids = [int(r['RecordId']) for r in rows]
    if ids != sorted(set(ids)):
        raise ValueError('Event record IDs must increase')
    records = []
    for row in rows:
        if row['Account'] != 'OfficeLabEmployee' or str(row['LogonType']) != '3':
            raise ValueError('Unexpected principal or logon type')
        stamp = datetime.fromisoformat(row['Utc'].replace('Z', '+00:00'))
        if stamp.utcoffset() is None or stamp.utcoffset().total_seconds() != 0:
            raise ValueError('Expected a UTC timestamp')
        selected = {key: row.get(key) for key in ('Utc','EventId','RecordId','Account','LogonType','Status','SubStatus')}
        records.append(('windows-signins.json', row['RecordId'], json.dumps(selected)))
    with sqlite3.connect(database) as db:
        db.execute('CREATE VIRTUAL TABLE IF NOT EXISTS records USING fts5(source, line UNINDEXED, raw)')
        db.execute("DELETE FROM records WHERE source = 'windows-signins.json'")
        db.executemany('INSERT INTO records VALUES(?,?,?)', records)
    print('Indexed three endpoint events; use search with OfficeLabEmployee or 4625.')

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    sub=parser.add_subparsers(dest='action',required=True)
    ing=sub.add_parser('index')
    ing.add_argument('--evidence-base', help='Published evidence directory on GitHub. Omit for local source links.')
    for arg in ['source','database','page']: ing.add_argument(arg,type=Path)
    search=sub.add_parser('search')
    win=sub.add_parser('import-windows')
    win.add_argument('export',type=Path); win.add_argument('database',type=Path)
    search.add_argument('database',type=Path); search.add_argument('query')
    args=parser.parse_args()
    if args.action=='index': build(args.source,args.database,args.page,args.evidence_base)
    elif args.action=='import-windows': import_windows(args.export,args.database)
    else:
        if not args.database.is_file(): parser.error('Database not found')
        with sqlite3.connect(args.database) as db:
            for name,num,line in db.execute('SELECT source,line,raw FROM records WHERE records MATCH ? ORDER BY rank',(args.query,)):
                print(f'{name}:{num}  {line}')

if __name__=='__main__': main()
