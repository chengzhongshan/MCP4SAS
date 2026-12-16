"""Native Python differential counterpart of test_macro_quoting_preflight.pl."""
import sys
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]))
from MCP4SAS_Use_Python.regression_replay import main
from MCP4SAS_Use_Python.source_analysis import analyze_source, macro_dependency_view

if __name__ == '__main__':
    escaped_percent = '%macro text; %let suffix=%str( %%); %mend; %actual_macro;'
    assert analyze_source(escaped_percent)['findings'] == []
    assert '%actual_macro' in macro_dependency_view(escaped_percent)
    assert analyze_source('%let x=%str(%%%);')['findings'][0]['type'] == 'unclosed_macro_invocation'
    raise SystemExit(main('macro_quoting_preflight'))
