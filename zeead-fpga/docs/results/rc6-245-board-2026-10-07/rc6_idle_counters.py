import json,time
from pathlib import Path
from tools.stage_sampling import ReadOnlyControlMap
m=ReadOnlyControlMap()
try:
    regs={'clock_hz':0x00c,'generation_status':0x804,'layer_status':0x504,'head_status':0x704,'matvec_status':0x204,'cycles':0x224,'read_beats':0x228,'write_beats':0x22c,'read_wait':0x230,'compute_stalls':0x234}
    a={k:m.read_u32(v) for k,v in regs.items()}
    time.sleep(.01)
    b={k:m.read_u32(v) for k,v in regs.items()}
    assert a==b, 'Counters changed between snapshots'
    assert not any(a[k]&1 for k in ('generation_status','layer_status','head_status','matvec_status')), 'Engine busy'
    a['scope']='Stable idle snapshot after matched generation profile; matrix counters refer to last command; software descriptor registers not used.'
    a['boot_id']=Path('/proc/sys/kernel/random/boot_id').read_text().strip()
    Path('build/rc6-idle-counters.json').write_text(json.dumps(a,indent=2)+'\n')
    print(json.dumps(a))
finally: m.close()
