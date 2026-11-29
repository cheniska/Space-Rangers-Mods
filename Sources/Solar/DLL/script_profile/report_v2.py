"""Decode SP2 records from SolHook.log; attribute supported mods conservatively.

Uses existing registry/encoding/BlockPar readers. Ambiguous merged config paths
are explicitly candidates, never silently assigned to one mod.
"""
from pathlib import Path
import argparse, bisect, collections, csv, html, json, re, sys

HERE=Path(__file__).resolve().parent
DEV=HERE.parents[1]
SHIP_KINDS={'ShipNextDay','AutoEquipInventory','AutoEquipArtefacts','RefreshDerivedStats','NpcHealth',
            'PirateNextDay','WarriorNextDay','KlingNextDay','TransportNextDay',
            'RangerNextDay','TranclucatorNextDay','RuinsNextDay'}
sys.path.insert(0,str(DEV/'HELPER_SCRIPTS'))
from srtools.common import read_text
from srtools.registry import inventory

def source_hash(text):
    h=0xcbf29ce484222325
    for b in text.encode('utf-16-le'):
        h=((h^b)*0x100000001b3)&0xffffffffffffffff
    return f'{h:016X}'

def parse_log(text):
    days=[];windows=[];current=None;pending_jobs=[]
    for line in text.splitlines():
        pos=line.find('SP2 ')
        if pos<0:continue
        line=line[pos:]
        if line.startswith('SP2 DAY '):
            row={k:int(v) for k,v in re.findall(r'(\w+)=(\d+)',line)}
            row['ms']=row['ticks']*1000/row['frequency'];days.append(row)
        elif line.startswith('SP2 JOB '):
            row={k:int(v) for k,v in re.findall(r'(\w+)=(\d+)',line)}
            row['ms']=row['ticks']*1000/row['frequency'];pending_jobs.append(row)
        elif line.startswith('SP2 REPORT '):
            current=dict(metadata={k:int(v) for k,v in re.findall(r'(\w+)=(\d+)',line)},rows=[],stages=[],samples=[],jobs=pending_jobs)
            pending_jobs=[]
            windows.append(current)
        elif current is not None and line.startswith('SP2 ROW\t'):
            p=line.split('\t',11)
            if len(p)!=12:raise ValueError('Truncated SP2 ROW')
            current['rows'].append(dict(id=int(p[1]),kind=p[2],calls=int(p[3]),
                inclusive_ms=int(p[4])/1000,own_ms=int(p[5])/1000,max_ms=int(p[6])/1000,
                interrupted=int(p[7]),total_calls=int(p[8]),total_inclusive_ms=int(p[9])/1000,
                total_own_ms=int(p[10])/1000,label=p[11]))
        elif current is not None and line.startswith('SP2 STARCOUNT\t'):
            p=line.split('\t')
            if len(p)!=4:raise ValueError('Truncated SP2 STARCOUNT')
            if not current['rows'] or current['rows'][-1]['id']!=int(p[1]) or current['rows'][-1]['kind']!='Star':
                raise ValueError('SP2 STARCOUNT without matching Star row')
            current['rows'][-1]['ships']=int(p[2]);current['rows'][-1]['missiles']=int(p[3])
        elif current is not None and line.startswith('SP2 STARCODE\t'):
            p=line.split('\t')
            if len(p)!=4:raise ValueError('Truncated SP2 STARCODE')
            if not current['rows'] or current['rows'][-1]['id']!=int(p[1]) or current['rows'][-1]['kind']!='Star':
                raise ValueError('SP2 STARCODE without matching Star row')
            current['rows'][-1]['script_calls']=int(p[2]);current['rows'][-1]['script_own_ms']=int(p[3])/1000
        elif current is not None and line.startswith('SP2 STARSTAGE\t'):
            p=line.split('\t')
            if len(p)!=4:raise ValueError('Truncated SP2 STARSTAGE')
            if not current['rows'] or current['rows'][-1]['id']!=int(p[1]) or current['rows'][-1]['kind']!='Star':
                raise ValueError('SP2 STARSTAGE without matching Star row')
            current['rows'][-1]['stage_markers']=int(p[2]);current['rows'][-1]['stage_covered_ms']=int(p[3])/1000
        elif current is not None and line.startswith('SP2 STAGE\t'):
            p=line.split('\t')
            if len(p)!=6:raise ValueError('Truncated SP2 STAGE')
            current['stages'].append(dict(star_stat=int(p[1]),stage=int(p[2]),calls=int(p[3]),
                ms=int(p[4])/1000,max_ms=int(p[5])/1000))
        elif current is not None and line.startswith('SP2 SAMPLE\t'):
            p=line.split('\t');current['samples'].append(dict(id=int(p[1]),count=int(p[2]),pcs=[int(v,16) for v in p[3:]]))
        elif current is not None and line.startswith('SP2 END '):
            current['complete']=True
            current['sampling']={k:int(v) for k,v in re.findall(r'(\w+)=(\d+)',line)}
    return days,windows

def owner_index():
    from srhd_modkit.blockpar import load_blockpar,BlockParNode,BlockParParameter
    rows,_=inventory(DEV/'SCRIPTING/KR_Modding_Knowledge')
    paths=collections.defaultdict(set);scripts=collections.defaultdict(set)
    hashes=collections.defaultdict(set);errors=[]
    def concat(node):
        return ''.join('{'+concat(e)+'}' if isinstance(e,BlockParNode) else e.value
                       if isinstance(e,BlockParParameter) else '' for e in node.entries)
    def walk(entries,prefix,owner):
        counts=collections.Counter()
        for node in entries:
            if not isinstance(node,BlockParNode):continue
            n=counts[node.name];counts[node.name]+=1
            path=prefix+'.'+node.name+(f':{n}' if n else '')
            paths[re.sub(r':\d+','',path).casefold()].add(owner)
            if node.parameters and ('code' in node.name.casefold() or node.name.casefold()=='condition'):
                hashes[source_hash(concat(node))].add(owner)
            walk(node.entries,path,owner)
    for row in rows:
        if row['status']!='supported':continue
        folder=Path(row['path'])
        if not folder.is_dir():continue
        owner=row.get('module_name') or row['name']
        for script_root in [folder/'DATA/Script',folder/'Data/Script']:
            if script_root.is_dir():
                for p in script_root.rglob('*.scr'):
                    scripts[p.name.casefold()].add(owner)
                    scripts[('Script.'+p.stem).casefold()].add(owner)
                break
        cfg=folder/'CFG'
        if not cfg.is_dir():continue
        for p in cfg.rglob('*.txt'):
            if p.stem.casefold() not in {'lang','main','cachedata'}:continue
            try:
                document=load_blockpar(p)
                if p.stem.casefold()=='cachedata':
                    for node in document.roots:
                        if node.name.casefold()=='script':
                            for param in node.parameters:scripts[('Script.'+param.key).casefold()].add(owner)
                else:walk(document.entries,'Lang' if p.stem.casefold()=='lang' else 'Main',owner)
            except Exception as exc:errors.append(dict(path=str(p),error=str(exc)))
    return dict(paths=paths,scripts=scripts,hashes=hashes,errors=errors)

def owners(label,index):
    label=re.sub(r'^(?:turn|outside): ','',label)
    label=label.split(' / function ',1)[0]
    digest=re.search(r' \[source#([0-9A-F]{16})\]',label)
    if digest:
        matches=sorted(index['hashes'].get(digest[1],[]))
        if matches:return matches,'source-hash'
        label=label[:digest.start()]
    if label.startswith('TEXT#'):
        return sorted(index['hashes'].get(label[5:21],[])),'source-hash'
    if label.startswith('SCR:'):
        key=label[4:].replace('\\','/').rsplit('/',1)[-1].casefold()
        return sorted(index['scripts'].get(key,[])),'script-file'
    if label.startswith('DAT:'):
        key=re.sub(r':\d+','',label[4:]).casefold()
        return sorted(index['paths'].get(key,[])),'merged-path-candidates'
    return [],'unresolved'

def split_caller(label):
    marker=' [caller='
    head,separator,tail=label.partition(marker)
    if separator and tail.endswith(']'):
        return head,tail[:-1]
    return label,''

def symbolize(pc,symbols,starts):
    if pc==0:return None
    i=bisect.bisect_right(starts,pc)-1
    if i>=0 and symbols[i][0]<=pc<symbols[i][1]:return symbols[i]
    return [pc,pc+1,f'0x{pc:08X} (DLL/OS/unmapped)','', 'external']

def summarize(days,windows,index,symbols):
    catalog_path=HERE/'stage_catalog.json'
    stage_catalog=json.loads(catalog_path.read_text(encoding='utf-8')) if catalog_path.exists() else {}
    starts=[s[0] for s in symbols];labels={};rows=[];stars=[];star_scripts=[];ship_parts=[];missile_steps=[];stage_rows=[];cat_guns_sections=[];galaxy_parts=[];hot=collections.Counter();inclusive_hot=collections.Counter();categories=collections.Counter()
    mod=collections.defaultdict(lambda:dict(own_ms=0.0,calls=0))
    for w in windows:
        if not w.get('complete'):continue
        star_by_stat={}
        for row in w['rows']:
            labels[row['id']]=row['label'];row=dict(row)
            own_label,row['caller']=split_caller(row['label'])
            row['owners'],row['attribution']=owners(own_label,index)
            if not row['owners'] and row['caller']:
                caller_owners,_=owners(row['caller'],index)
                if len(caller_owners)==1:
                    row['owners'],row['attribution']=caller_owners,'caller-context'
            row['phase']='turn' if row['label'].startswith('turn: ') else 'outside'
            rows.append(row)
            if row['kind']=='Star':
                match=re.search(r'Star.NextDay id=(\d+) film=(\d+) (.*)$',row['label'])
                if match:
                    stars.append(dict(day=w['metadata'].get('day',0),star_id=int(match[1]),film=int(match[2]),
                        name=match[3],calls=row['calls'],inclusive_ms=row['inclusive_ms'],own_ms=row['own_ms'],
                        ships=row.get('ships',0),missiles=row.get('missiles',0),
                        script_calls=row.get('script_calls',0),script_own_ms=row.get('script_own_ms',0.0),max_ms=row['max_ms'],
                        interrupted=row['interrupted'],stage_markers=row.get('stage_markers',0),
                        stage_covered_ms=row.get('stage_covered_ms',0.0)))
                    star_by_stat[row['id']]=stars[-1]
            if row['kind']=='StarScript':
                match=re.search(r'Star.NextDay id=(\d+) film=(\d+) (.*?) \| (.*)$',row['label'])
                if match:
                    script_owners,attribution=owners(match[4],index)
                    star_scripts.append(dict(day=w['metadata'].get('day',0),star_id=int(match[1]),film=int(match[2]),
                        name=match[3],script=match[4],owners=script_owners,attribution=attribution,
                        calls=row['calls'],own_ms=row['own_ms'],max_ms=row['max_ms']))
            if row['kind'] in SHIP_KINDS:
                match=re.search(r'Star.NextDay id=(\d+) film=(\d+) (.*?) \| Ship\.(\w+)$',row['label'])
                if match:
                    ship_parts.append(dict(day=w['metadata'].get('day',0),star_id=int(match[1]),film=int(match[2]),
                        name=match[3],part=match[4],calls=row['calls'],inclusive_ms=row['inclusive_ms'],
                        own_ms=row['own_ms'],max_ms=row['max_ms'],interrupted=row['interrupted']))
            if row['kind']=='MissileStep':
                match=re.search(r'Missile.StepDay id=(\d+) film=(\d+) (.*)$',row['label'])
                if match:
                    missile_steps.append(dict(day=w['metadata'].get('day',0),star_id=int(match[1]),film=int(match[2]),
                        name=match[3],calls=row['calls'],inclusive_ms=row['inclusive_ms'],
                        max_ms=row['max_ms'],interrupted=row['interrupted']))
            if row['kind']=='Run':
                match=re.search(r'SCR:Script\.Cat_Guns / function (ProfileCatShops|ProfileCatDaily|ProfileCatNewShips)$',row['label'])
                if match:
                    cat_guns_sections.append(dict(day=w['metadata'].get('day',0),section=match[1],
                        calls=row['calls'],inclusive_ms=row['inclusive_ms'],own_ms=row['own_ms'],
                        max_ms=row['max_ms'],interrupted=row['interrupted']))
            # Exclusive pieces partition instrumented frames; inclusive times
            # must never be added across nested script/function calls.
            key=row['owners'][0] if len(row['owners'])==1 else ('AMBIGUOUS: '+', '.join(row['owners']) if row['owners'] else 'UNATTRIBUTED')
            if row['kind'] not in ({'TurnJob','Galaxy','Star','MissileStep','StarScript'} | SHIP_KINDS):
                mod[(row['phase'],key)]['own_ms']+=row['own_ms']
                mod[(row['phase'],key)]['calls']+=row['calls']
        for stage in w.get('stages',[]):
            star=star_by_stat.get(stage['star_stat'])
            if star is None:continue
            meta=stage_catalog.get(str(stage['stage']),{})
            stage_rows.append(dict(day=w['metadata'].get('day',0),star_id=star['star_id'],film=star['film'],
                name=star['name'],stage=stage['stage'],group=meta.get('group','unknown'),
                source_line=meta.get('source_line',0),context=meta.get('context',''),
                calls=stage['calls'],ms=stage['ms'],max_ms=stage['max_ms']))
        for sample in w['samples']:
            seen=set();sample['stack']=[]
            for depth,pc in enumerate(sample['pcs']):
                s=symbolize(pc if depth==0 else max(0,pc-1),symbols,starts)
                if s is None:continue
                sample['stack'].append(dict(function=s[2],unit=s[3],category=s[4],address=f'0x{pc:08X}'))
                key=(s[2],s[3],s[4],labels.get(sample['id'],f"stat#{sample['id']}"))
                if key not in seen:
                    seen.add(key);inclusive_hot[key]+=sample['count']
                if depth==0:
                    hot[(s[2],s[3],s[4],labels.get(sample['id'],f"stat#{sample['id']}"))]+=sample['count']
                    categories[s[4]]+=sample['count']
        galaxy_ms=sum(row['inclusive_ms'] for row in w['rows'] if row['kind']=='Galaxy')
        galaxy_star_ms=sum(row['inclusive_ms'] for row in w['rows'] if row['kind']=='Star' and 'film=0 ' in row['label'])
        if galaxy_ms:
            galaxy_parts.append(dict(day=w['metadata'].get('day',0),galaxy_ms=galaxy_ms,
                stars_ms=galaxy_star_ms,other_ms=max(0,galaxy_ms-galaxy_star_ms),
                star_calls=sum(row['calls'] for row in w['rows'] if row['kind']=='Star' and 'film=0 ' in row['label'])))
    missile_by_star={(r['day'],r['star_id'],r['film']):r for r in missile_steps}
    for star in stars:
        missile=missile_by_star.get((star['day'],star['star_id'],star['film']))
        star['missile_calls']=missile['calls'] if missile else 0
        star['missile_step_ms']=missile['inclusive_ms'] if missile else 0.0
        star['other_star_ms']=max(0.0,star['inclusive_ms']-star['missile_step_ms'])
        star['stage_gap_ms']=round(star['inclusive_ms']-star['stage_covered_ms'],3) if star['stage_covered_ms'] else None
    ship_part_totals=collections.defaultdict(lambda:dict(calls=0,inclusive_ms=0.0,own_ms=0.0,max_ms=0.0))
    for part in ship_parts:
        agg=ship_part_totals[(part['day'],part['part'])]
        agg['calls']+=part['calls'];agg['inclusive_ms']+=part['inclusive_ms'];agg['own_ms']+=part['own_ms']
        agg['max_ms']=max(agg['max_ms'],part['max_ms'])
    ship_part_totals=[dict(day=day,part=part,**values) for (day,part),values in ship_part_totals.items()]
    stage_totals=collections.defaultdict(lambda:dict(calls=0,ms=0.0,max_ms=0.0))
    stage_days=collections.defaultdict(lambda:dict(calls=0,ms=0.0,max_ms=0.0))
    for row in stage_rows:
        for key,group in ((row['stage'],stage_totals),((row['day'],row['stage']),stage_days)):
            agg=group[key];agg['calls']+=row['calls'];agg['ms']+=row['ms'];agg['max_ms']=max(agg['max_ms'],row['max_ms'])
    def stage_summary(key,agg,day=None):
        stage=key if day is None else key[1]
        meta=stage_catalog.get(str(stage),{})
        return dict(**({'day':key[0]} if day is not None else {}),stage=stage,
            group=meta.get('group','unknown'),source_line=meta.get('source_line',0),
            context=meta.get('context',''),calls=agg['calls'],ms=round(agg['ms'],3),max_ms=agg['max_ms'])
    stage_totals=[stage_summary(k,v) for k,v in stage_totals.items()]
    stage_days=[stage_summary(k,v,True) for k,v in stage_days.items()]
    mods=[dict(phase=k[0],mod=k[1],**v) for k,v in mod.items()]
    hotspots=[dict(function=k[0],unit=k[1],category=k[2],context=k[3],samples=v) for k,v in hot.most_common()]
    inclusive_hotspots=[dict(function=k[0],unit=k[1],category=k[2],context=k[3],samples=v) for k,v in inclusive_hot.most_common()]
    jobs=[job for window in windows if window.get('complete') for job in window.get('jobs',[])]
    compute=[dict(day=w['metadata'].get('day',0),ms=w['metadata'].get('compute_us',0)/1000,
                  first_window=w['metadata'].get('day',0)==1) for w in windows if w.get('complete')]
    phases=[]
    for window in windows:
        if not window.get('complete'):continue
        window_jobs=window.get('jobs',[])
        per_kind={kind:sum(job['ms'] for job in window_jobs if job['kind']==kind) for kind in (1,2,3)}
        complete_timeline=bool(window_jobs) and all('start_qpc' in job and 'end_qpc' in job for job in window_jobs)
        span_ms=(max(job['end_qpc'] for job in window_jobs)-min(job['start_qpc'] for job in window_jobs))*1000/window_jobs[0]['frequency'] if complete_timeline else None
        total_ms=sum(job['ms'] for job in window_jobs)
        phases.append(dict(day=window['metadata'].get('day',0),first_window=window['metadata'].get('day',0)==1,
                           job_count=len(window_jobs),prepare_ms=per_kind[3],player_star_ms=per_kind[2],
                           galaxy_ms=per_kind[1],total_compute_ms=total_ms,
                           span_ms=span_ms,between_jobs_ms=max(0,span_ms-total_ms) if span_ms is not None else None))
    by_turn=collections.defaultdict(list)
    for job in jobs:
        if job.get('start_turn',0)>0:by_turn[job['start_turn']].append(job)
    turn_phases=[]
    for turn,turn_jobs in sorted(by_turn.items()):
        total_ms=sum(job['ms'] for job in turn_jobs)
        span_ms=(max(job['end_qpc'] for job in turn_jobs)-min(job['start_qpc'] for job in turn_jobs))*1000/turn_jobs[0]['frequency']
        turn_phases.append(dict(start_turn=turn,end_turn=max(job.get('end_turn',turn) for job in turn_jobs),
                                job_count=len(turn_jobs),prepare_ms=sum(job['ms'] for job in turn_jobs if job['kind']==3),
                                player_star_ms=sum(job['ms'] for job in turn_jobs if job['kind']==2),
                                galaxy_ms=sum(job['ms'] for job in turn_jobs if job['kind']==1),
                                total_compute_ms=total_ms,span_ms=span_ms,
                                between_jobs_ms=max(0,span_ms-total_ms)))
    return dict(days=days,jobs=jobs,compute=compute,phases=phases,turn_phases=turn_phases,windows=windows,rows=rows,stars=sorted(stars,key=lambda x:-x['inclusive_ms']),star_scripts=sorted(star_scripts,key=lambda x:-x['own_ms']),ship_parts=sorted(ship_parts,key=lambda x:-x['inclusive_ms']),ship_part_totals=sorted(ship_part_totals,key=lambda x:(x['day'],-x['inclusive_ms'])),missile_steps=sorted(missile_steps,key=lambda x:-x['inclusive_ms']),stage_rows=sorted(stage_rows,key=lambda x:-x['ms']),stage_totals=sorted(stage_totals,key=lambda x:-x['ms']),stage_days=sorted(stage_days,key=lambda x:(x['day'],-x['ms'])),galaxy_parts=galaxy_parts,cat_guns_sections=cat_guns_sections,mods=sorted(mods,key=lambda x:-x['own_ms']),hotspots=hotspots,
                inclusive_hotspots=inclusive_hotspots,sample_categories=dict(categories),index_errors=index['errors'],
                notes=['Все замеры — wall time с включённым профилировщиком.',
                       'TGalaxy.NextDay — часть хода. Расчётные задачи: 1 — галактика, 2 — система игрока, 3 — подготовка системы.',
                       'compute_ms — сумма завершённых расчётных задач между отчётами, без ожидания игрока и проигрывания анимации. Первое окно может быть неполным.',
                       'Фазы по start_turn: total_compute_ms — сумма длительностей задач TThreadCalc для этого номера хода; подготовка может начаться до нажатия кнопки.',
                       'span_ms включает промежутки между задачами, в том числе анимацию и ожидание; between_jobs_ms в расчёт не входит.',
                       'ROW: точные интервалы QPC, включая влияние измерений; callback_us оценивает часть накладных расходов.',
                       'В таблице звёзд ships и missiles — число объектов на входе в TStar.NextDay; время звезды включает вложенные скрипты.',
                       'other_ms — время Galaxy.NextDay за вычетом вызовов TStar.NextDay без записи фильма; в него входят скрипты галактики и прочая работа.',
                       'Участки Cat_Guns показывают inclusive время функций; их нельзя складывать с собственным временем мода.',
                       'Отчёт охватывает время с предыдущего отчёта; turn/outside разделены.',
                       'Собственное время вычитает вложенные измеряемые вызовы. Inclusive нельзя суммировать.',
                       'Сумма по моду — инструментированные собственные интервалы, а не полный вклад в wall time хода.',
                       'Выборка стеков статистическая; количество samples не является миллисекундами.',
                       'EBP-обход может пропускать функции без кадров; inclusive samples разных функций нельзя суммировать.',
                       'Пути объединённых DAT указывают кандидатов: несколько модов могут дополнять один блок.',
                       'Атрибуция caller-context означает вызов внутри названного обработчика, а не совпадение исходника дочернего кода.',
                       'Неизвестные/неподдерживаемые и исходники только в DAT могут остаться без атрибуции.'])

def write_outputs(report,out,top):
    out.mkdir(parents=True,exist_ok=True)
    (out/'report.json').write_text(json.dumps(report,ensure_ascii=False,indent=2),encoding='utf-8')
    for name in ['rows','stars','star_scripts','ship_parts','ship_part_totals','missile_steps','stage_rows','stage_totals','stage_days','galaxy_parts','cat_guns_sections','mods','hotspots','inclusive_hotspots','days','jobs','compute','phases','turn_phases']:
        rows=report[name]
        if not rows:continue
        with (out/(name+'.csv')).open('w',encoding='utf-8-sig',newline='') as f:
            fields=list(dict.fromkeys(key for row in rows for key in row))
            writer=csv.DictWriter(f,fieldnames=fields);writer.writeheader();writer.writerows(rows)
    def table(rows,keys):
        def value(v):return f'{v:.3f}' if isinstance(v,float) else str(v)
        return '<table><thead><tr>'+''.join('<th>'+html.escape(k)+'</th>' for k in keys)+'</tr></thead><tbody>'+''.join(
            '<tr>'+''.join('<td>'+html.escape(value(row.get(k,'')))+'</td>' for k in keys)+'</tr>' for row in rows)+'</tbody></table>'
    parts=['<!doctype html><meta charset="utf-8"><title>Профиль скриптов SRHD</title>',
           '<style>body{font:15px system-ui;margin:32px;background:#111827;color:#e5e7eb}table{border-collapse:collapse;width:100%;margin-bottom:32px}th,td{padding:8px;border-bottom:1px solid #374151;text-align:left;vertical-align:top}th{cursor:pointer;background:#1f2937}td{overflow-wrap:anywhere}h1,h2{color:#93c5fd}</style>',
           '<h1>Профиль выполнения SRHD</h1>',
           '<p>Заголовки таблиц сортируют строки. Все интервалы представлены в мс.</p>',
           '<ul>'+''.join('<li>'+html.escape(x)+'</li>' for x in report['notes'])+'</ul>',
           '<h2>Расчётные задачи по игровому ходу</h2>',table(report['turn_phases'],['start_turn','end_turn','job_count','prepare_ms','player_star_ms','galaxy_ms','total_compute_ms','span_ms','between_jobs_ms']),
           '<h2>Задачи между окнами отчёта</h2>',table(report['phases'],['day','job_count','prepare_ms','player_star_ms','galaxy_ms','total_compute_ms','span_ms','between_jobs_ms','first_window']),
           '<h2>Расчётные задачи</h2>',table(report['jobs'],['kind','start_turn','end_turn','ms','start_qpc','end_qpc','thread']),
           '<h2>TGalaxy.NextDay: галактическая часть хода</h2>',table(report['days'],['serial','turn','ms']),
           '<h2>Галактика: звёзды и остальная работа</h2>',table(report['galaxy_parts'],['day','galaxy_ms','stars_ms','other_ms','star_calls']),
           '<h2>Время расчёта по звёздам</h2>',table(report['stars'],['day','star_id','film','name','calls','ships','missiles','inclusive_ms','stage_covered_ms','stage_gap_ms','stage_markers','script_calls','script_own_ms','missile_calls','missile_step_ms','other_star_ms','max_ms','interrupted']),
           '<p>Этапы TStar.NextDay последовательно разделяют время звезды; stage_gap_ms контролирует полноту. Время скриптов и ракет входит в этапы и показано отдельно для детализации.</p>',
           '<h2>Этапы TStar.NextDay: суммарно</h2>',table(report['stage_totals'],['stage','group','source_line','context','calls','ms','max_ms']),
           '<h2>Этапы TStar.NextDay по окнам</h2>',table(report['stage_days'],['day','stage','group','source_line','context','calls','ms','max_ms']),
           '<h2>Самые дорогие этапы в отдельных звёздах</h2>',table(report['stage_rows'][:max(200,top)],['day','star_id','name','stage','group','source_line','context','calls','ms','max_ms']),
           '<h2>Ship.NextDay и вложенные операции по окнам</h2>',table(report['ship_part_totals'],['day','part','calls','inclusive_ms','own_ms','max_ms']),
           '<h2>Операции кораблей по звёздам</h2>',table(report['ship_parts'][:max(200,top)],['day','star_id','name','part','calls','inclusive_ms','own_ms','max_ms']),
           '<h2>Скрипты внутри звёзд: собственное время</h2>',table(report['star_scripts'][:top],['day','star_id','name','script','owners','calls','own_ms','max_ms']),
           '<h2>TMissile.StepDay по звёздам</h2>',table(report['missile_steps'],['day','star_id','film','name','calls','inclusive_ms','max_ms','interrupted']),
           '<h2>Участки Cat_Guns</h2>',table(report['cat_guns_sections'],['day','section','calls','inclusive_ms','own_ms','max_ms','interrupted']),
           '<h2>Моды: собственное измеренное время</h2>',table(report['mods'][:top],['phase','mod','own_ms','calls']),
           '<h2>Скрипты и внутренние операции</h2>',table(sorted(report['rows'],key=lambda x:-x['own_ms'])[:top],['phase','kind','label','caller','owners','attribution','calls','inclusive_ms','own_ms','max_ms','interrupted']),
           '<h2>Горячие функции: выборка стеков</h2>',table(report['hotspots'][:top],['function','unit','category','samples','context']),
           '<h2>Функции в стеках, включая вложенную работу</h2>',table(report['inclusive_hotspots'][:top],['function','unit','category','samples','context']),
           '<script>document.querySelectorAll("th").forEach(h=>h.onclick=()=>{let t=h.closest("table"),b=t.tBodies[0],i=h.cellIndex,dir=h.dataset.dir==="1"?-1:1;h.dataset.dir=dir;[...b.rows].sort((a,c)=>{let x=a.cells[i].textContent,y=c.cells[i].textContent;return dir*(x!==""&&y!==""&&Number.isFinite(+x)&&Number.isFinite(+y)?+x-+y:x.localeCompare(y))}).forEach(r=>b.append(r))})</script>']
    (out/'report.html').write_text('\n'.join(parts),encoding='utf-8')

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument('--log',type=Path,default=Path('E:/disasm2500/SolHook.log'))
    p.add_argument('--out',type=Path,default=DEV/'TMP/reports/script_profile')
    p.add_argument('--top',type=int,default=50)
    p.add_argument('--last',type=int,default=20,help='Последние N окон; 0 — весь лог, может потребовать много памяти')
    a=p.parse_args();text=read_text(a.log)[0]
    if a.last>0:
        offsets=[m.start() for m in re.finditer('SP2 REPORT ',text)]
        if len(offsets)>a.last:
            start=offsets[-a.last]
            day=text.rfind('SP2 DAY ',0,start)
            text=text[day if day>=0 else start:]
    days,windows=parse_log(text)
    if not windows:raise SystemExit('SP2 REPORT отсутствует: выполните ход или нажмите F8 на карте при Enable=1.')
    verified=json.loads((HERE/'ida_verified.json').read_text(encoding='utf-8'))
    report=summarize(days,windows,owner_index(),verified['symbols'])
    write_outputs(report,a.out,max(1,a.top))
    print(f"Ходов: {len(days)}; окон: {len(windows)}; интервалов: {len(report['rows'])}")
    print(a.out/'report.html')
if __name__=='__main__':main()
