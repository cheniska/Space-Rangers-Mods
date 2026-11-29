import sys,unittest
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from check_opt_test_log import inspect,FEATURES
def valid():
 return '\n'.join(['SO_OPT_REPORT BEGIN session=1']+[
  f'SO_OPT_REPORT session=1 feature={name} status=PASS compared=2 different=0 errors=0 and_compared=1 or_compared=1'for name in FEATURES
 ]+['SO_OPT_REPORT END session=1 marker=1 script_errors=0 native_pass=7/7 status=PASS'])
class Reports(unittest.TestCase):
 def test_complete(self):self.assertEqual(inspect(valid())['status'],'PASS')
 def test_script_failure_is_fail_not_incomplete(self):
  text=valid().replace('script_errors=0','script_errors=1').replace('native_pass=7/7 status=PASS','native_pass=7/7 status=FAIL')
  self.assertEqual(inspect(text)['status'],'FAIL')
 def test_native_difference_is_fail(self):
  self.assertEqual(inspect(valid().replace('different=0','different=1',1))['status'],'FAIL')
 def test_no_old_pass_after_new_start(self):self.assertEqual(inspect(valid()+'\nSO_OPT_REPORT BEGIN session=2')['status'],'INCOMPLETE')
 def test_total_does_not_replace_feature_coverage(self):
  text='\n'.join(line for line in valid().splitlines()if 'feature=CopyFromFast'not in line)
  self.assertEqual(inspect(text)['status'],'INCOMPLETE')
 def test_zero_comparisons_not_pass(self):self.assertEqual(inspect(valid().replace('compared=2','compared=0'))['status'],'INCOMPLETE')
 def test_either_operator_missing(self):self.assertEqual(inspect(valid().replace('or_compared=1','or_compared=0'))['status'],'INCOMPLETE')
 def test_absence(self):self.assertEqual(inspect('module Install OK')['status'],'NOT_RUN')
 def test_report_error_invalidates_previous_success(self):self.assertEqual(inspect(valid()+'\nSO_OPT_REPORT ERROR begin; no acceptance')['status'],'INCOMPLETE')
 def test_truncated_count_is_not_a_pass(self):self.assertEqual(inspect(valid().replace('compared=2','compared=broken'))['status'],'INCOMPLETE')
if __name__=='__main__':unittest.main()
