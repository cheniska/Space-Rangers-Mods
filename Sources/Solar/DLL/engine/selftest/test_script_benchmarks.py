import sys,unittest
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from compare_script_benchmarks import FEATURES,read_run,compare
def log(mode=0,ms=200):
    return '\n'.join(['SCRIPT_BENCH BEGIN version=4 payload=abc trigger=load world='+'a'*64+' run=1 turn=304',f'SCRIPT_BENCH CONFIG version=4 smoke=0 repeats=3 scale=1 modes={",".join([str(mode)]*7)}']+[
        f'SCRIPT_BENCH ROW feature={f} sample={n} mode={mode} ms={ms} ops=10 checksum=5 expected=5 errors=0'for f in FEATURES for n in range(1,4)
    ]+['SCRIPT_BENCH COMPLETE errors=0 warmup=1 samples=3 clock=GetTickCount','SCRIPT_BENCH END run=1 errors=0'])
class Benchmarks(unittest.TestCase):
    def test_pair(self):self.assertEqual(compare(read_run(log()),read_run(log(1,100)))['rows'][0]['speedup'],2)
    def test_short_is_not_speedup(self):self.assertIsNone(compare(read_run(log()),read_run(log(1,0)))['rows'][0]['speedup'])
    def test_missing_end(self):
        with self.assertRaises(ValueError):read_run(log().rsplit('\n',1)[0])
    def test_workload_changed(self):
        with self.assertRaises(ValueError):compare(read_run(log()),read_run(log(1).replace('ops=10','ops=11')))
    def test_latest_partial_rejects_old_pass(self):
        with self.assertRaises(ValueError):read_run(log()+'\nSCRIPT_BENCH BEGIN version=4 payload=abc run=2')
    def test_mode2_rejected(self):
        with self.assertRaises(ValueError):read_run(log(2))
    def test_checksum_failure(self):
        with self.assertRaises(ValueError):read_run(log().replace('checksum=5','checksum=4',1))
    def test_other_save_rejected(self):
        with self.assertRaises(ValueError):compare(read_run(log()),read_run(log(1).replace('world='+'a'*64,'world='+'b'*64)))
    def test_old_newgame_log_rejected(self):
        with self.assertRaises(ValueError):read_run(log().replace('version=4','version=3'))
if __name__=='__main__':unittest.main()
