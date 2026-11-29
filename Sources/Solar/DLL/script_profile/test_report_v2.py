import unittest
import report_v2 as r

class ReportTests(unittest.TestCase):
    def test_nested_and_units(self):
        log='''SP2 DAY serial=1 turn=42 ticks=2000 frequency=10000
SP2 REPORT day=1 frequency=10000
SP2 ROW\t0\tRun\t1\t200000\t100000\t200000\t0\t1\t200000\t100000\tturn: SCR:test.scr
SP2 ROW\t1\tRun\t1\t100000\t100000\t100000\t0\t1\t100000\t100000\tturn: SCR:test.scr / function inner
SP2 SAMPLE\t0\t5\t00001004\t00000000
SP2 END samples=5 samples_dropped=0'''
        days,w=r.parse_log(log)
        idx=dict(scripts={'test.scr':{'TestMod'}},paths={},hashes={},errors=[])
        report=r.summarize(days,w,idx,[[0x1000,0x1010,'SF_Test','aScriptFun.pas','builtin']])
        self.assertEqual(days[0]['ms'],200)
        self.assertEqual(report['mods'][0]['own_ms'],200)
        self.assertEqual(report['hotspots'][0]['function'],'SF_Test')
        self.assertEqual(report['hotspots'][0]['samples'],5)
    def test_ambiguous_config(self):
        idx=dict(scripts={},paths={'lang.info.test':{'A','B'}},hashes={},errors=[])
        self.assertEqual(r.owners('turn: DAT:Lang.Info.Test',idx),(['A','B'],'merged-path-candidates'))
    def test_incomplete_window(self):
        _,w=r.parse_log('SP2 REPORT day=1\n')
        report=r.summarize([],w,dict(scripts={},paths={},hashes={},errors=[]),[])
        self.assertEqual(report['rows'],[])
    def test_hash_utf16(self):
        self.assertEqual(r.source_hash(''), 'CBF29CE484222325')
        self.assertNotEqual(r.source_hash('int x=1;'),r.source_hash('int x=2;'))
    def test_logical_script_resource(self):
        idx=dict(scripts={'script.foo':{'FooMod'}},paths={},hashes={},errors=[])
        self.assertEqual(r.owners('turn: SCR:Script.Foo',idx),(['FooMod'],'script-file'))
    def test_engine_job_is_not_a_mod(self):
        log='SP2 REPORT day=1\nSP2 ROW\t0\tTurnJob\t1\t1000\t1000\t1000\t0\t1\t1000\t1000\tturn: TurnJob.Galaxy\nSP2 END samples=0 samples_dropped=0'
        days,w=r.parse_log(log)
        report=r.summarize(days,w,dict(scripts={},paths={},hashes={},errors=[]),[])
        self.assertEqual(report['mods'],[])
    def test_star_time_and_counts_are_not_charged_to_mods(self):
        log='SP2 REPORT day=2\nSP2 ROW\t3\tStar\t1\t12000\t11000\t12000\t0\t1\t12000\t11000\tturn: Star.NextDay id=123 film=0 SyntheticStar\nSP2 STARCOUNT\t3\t5\t2\nSP2 END samples=0 samples_dropped=0'
        days,w=r.parse_log(log)
        report=r.summarize(days,w,dict(scripts={},paths={},hashes={},errors=[]),[])
        self.assertEqual(report['stars'][0]['inclusive_ms'],12)
        self.assertEqual((report['stars'][0]['ships'],report['stars'][0]['missiles']),(5,2))
        self.assertEqual(report['mods'],[])
    def test_missile_step_partitions_star_time(self):
        log='''SP2 REPORT day=2
SP2 ROW\t3\tStar\t1\t12000\t5000\t12000\t0\t1\t12000\t5000\tturn: Star.NextDay id=123 film=0 SyntheticStar
SP2 STARCOUNT\t3\t5\t2
SP2 ROW\t4\tMissileStep\t7\t7000\t7000\t2000\t0\t7\t7000\t7000\tturn: Missile.StepDay id=123 film=0 SyntheticStar
SP2 END samples=0 samples_dropped=0'''
        days,w=r.parse_log(log)
        report=r.summarize(days,w,dict(scripts={},paths={},hashes={},errors=[]),[])
        star=report['stars'][0]
        self.assertEqual((star['missile_calls'],star['missile_step_ms'],star['other_star_ms']),(7,7,5))
        self.assertEqual(report['missile_steps'][0]['star_id'],123)
        self.assertEqual(report['mods'],[])
    def test_script_time_within_star_keeps_mod_attribution_separate(self):
        log='''SP2 REPORT day=2
SP2 ROW\t3\tStar\t1\t12000\t5000\t12000\t0\t1\t12000\t5000\tturn: Star.NextDay id=123 film=0 SyntheticStar
SP2 STARCOUNT\t3\t5\t2
SP2 STARCODE\t3\t3\t4000
SP2 ROW\t4\tRun\t3\t4000\t4000\t2000\t0\t3\t4000\t4000\tturn: SCR:Script.Mod_Test
SP2 ROW\t5\tStarScript\t3\t4000\t4000\t2000\t0\t3\t4000\t4000\tturn: Star.NextDay id=123 film=0 SyntheticStar | turn: SCR:Script.Mod_Test
SP2 END samples=0 samples_dropped=0'''
        days,w=r.parse_log(log)
        idx=dict(scripts={'script.mod_test':{'TestMod'}},paths={},hashes={},errors=[])
        report=r.summarize(days,w,idx,[])
        self.assertEqual((report['stars'][0]['script_calls'],report['stars'][0]['script_own_ms']),(3,4))
        self.assertEqual(report['star_scripts'][0]['owners'],['TestMod'])
        self.assertEqual(report['star_scripts'][0]['own_ms'],4)
        self.assertEqual(report['mods'][0]['own_ms'],4)
    def test_stage_intervals_partition_star_and_link_source(self):
        log='''SP2 REPORT day=2 stage_dropped=0 stage_faults=0
SP2 ROW\t3\tStar\t1\t12000\t5000\t12000\t0\t1\t12000\t5000\tturn: Star.NextDay id=123 film=0 SyntheticStar
SP2 STARCOUNT\t3\t5\t2
SP2 STARCODE\t3\t0\t0
SP2 STARSTAGE\t3\t2\t11990
SP2 STAGE\t3\t0\t1\t1000\t1000
SP2 STAGE\t3\t1\t1\t10990\t10990
SP2 END samples=0 samples_dropped=0'''
        days,w=r.parse_log(log)
        report=r.summarize(days,w,dict(scripts={},paths={},hashes={},errors=[]),[])
        star=report['stars'][0]
        self.assertEqual((star['stage_markers'],star['stage_covered_ms'],star['stage_gap_ms']),(2,11.99,0.01))
        self.assertEqual(sum(x['ms'] for x in report['stage_rows']),11.99)
        self.assertTrue(report['stage_totals'][0]['source_line'])
    def test_ship_operations_are_nested_in_star_and_not_mod_time(self):
        log='''SP2 REPORT day=2
SP2 ROW\t3\tStar\t1\t12000\t5000\t12000\t0\t1\t12000\t5000\tturn: Star.NextDay id=123 film=0 SyntheticStar
SP2 STARCOUNT\t3\t5\t2
SP2 ROW\t4\tShipNextDay\t5\t7000\t3000\t2000\t0\t5\t7000\t3000\tturn: Star.NextDay id=123 film=0 SyntheticStar | Ship.ShipNextDay
SP2 ROW\t5\tAutoEquipInventory\t5\t4000\t4000\t1000\t0\t5\t4000\t4000\tturn: Star.NextDay id=123 film=0 SyntheticStar | Ship.AutoEquipInventory
SP2 END samples=0 samples_dropped=0'''
        days,w=r.parse_log(log)
        report=r.summarize(days,w,dict(scripts={},paths={},hashes={},errors=[]),[])
        self.assertEqual(len(report['ship_parts']),2)
        self.assertEqual(report['ship_part_totals'][0]['part'],'ShipNextDay')
        self.assertEqual(report['ship_part_totals'][0]['inclusive_ms'],7)
        self.assertEqual(report['mods'],[])
    def test_galaxy_and_cat_guns_sections(self):
        log='''SP2 REPORT day=3
SP2 ROW\t0\tGalaxy\t1\t100000\t80000\t100000\t0\t1\t100000\t80000\tturn: Galaxy.NextDay
SP2 ROW\t1\tStar\t1\t60000\t55000\t60000\t0\t1\t60000\t55000\tturn: Star.NextDay id=4 film=0 Vega
SP2 STARCOUNT\t1\t9\t3
SP2 ROW\t2\tRun\t1\t12000\t9000\t12000\t0\t1\t12000\t9000\tturn: SCR:Script.Cat_Guns / function ProfileCatDaily
SP2 END samples=0 samples_dropped=0'''
        days,w=r.parse_log(log)
        idx=dict(scripts={'script.cat_guns':{'Cat_Guns'}},paths={},hashes={},errors=[])
        report=r.summarize(days,w,idx,[])
        self.assertEqual((report['galaxy_parts'][0]['stars_ms'],report['galaxy_parts'][0]['other_ms']),(60,40))
        self.assertEqual(report['cat_guns_sections'][0]['section'],'ProfileCatDaily')
        self.assertEqual(report['cat_guns_sections'][0]['inclusive_ms'],12)
    def test_unresolved_code_keeps_caller_context(self):
        label='turn: UNRESOLVED:33CBA4C0 [caller=turn: DAT:Lang.Test.Absorber.OnActCode [source#1234567890ABCDEF]]'
        log='SP2 REPORT day=1\nSP2 ROW\t0\tRun\t3\t3000\t2000\t1000\t0\t3\t3000\t2000\t'+label+'\nSP2 END samples=0 samples_dropped=0'
        days,w=r.parse_log(log)
        idx=dict(scripts={},paths={},hashes={'1234567890ABCDEF':{'PolDefence'}},errors=[])
        report=r.summarize(days,w,idx,[])
        row=report['rows'][0]
        self.assertEqual(row['caller'],'turn: DAT:Lang.Test.Absorber.OnActCode [source#1234567890ABCDEF]')
        self.assertEqual(row['owners'],['PolDefence'])
        self.assertEqual(row['attribution'],'caller-context')
        self.assertEqual(report['mods'][0]['own_ms'],2)
    def test_complete_calculation_phases_and_wait_gap(self):
        log='''SP2 JOB kind=3 ticks=100 frequency=1000 start_turn=41 end_turn=41 start_qpc=100 end_qpc=200 thread=7
SP2 JOB kind=2 ticks=200 frequency=1000 start_turn=41 end_turn=41 start_qpc=250 end_qpc=450 thread=7
SP2 JOB kind=1 ticks=400 frequency=1000 start_turn=41 end_turn=42 start_qpc=500 end_qpc=900 thread=7
SP2 REPORT day=2 frequency=1000 compute_us=700000
SP2 END samples=0 samples_dropped=0'''
        days,w=r.parse_log(log)
        report=r.summarize(days,w,dict(scripts={},paths={},hashes={},errors=[]),[])
        phase=report['phases'][0]
        self.assertEqual((phase['prepare_ms'],phase['player_star_ms'],phase['galaxy_ms']),(100,200,400))
        self.assertEqual((phase['total_compute_ms'],phase['span_ms'],phase['between_jobs_ms']),(700,800,100))
        self.assertEqual(report['jobs'][-1]['end_turn'],42)
        self.assertEqual(report['turn_phases'][0]['start_turn'],41)
        self.assertEqual(report['turn_phases'][0]['total_compute_ms'],700)

if __name__=='__main__':unittest.main()
