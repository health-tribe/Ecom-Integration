import ast
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

def test_provisioning_never_activates_mapping():
    tree = ast.parse((ROOT / 'services/chia_rotation_provisioning.py').read_text())
    fn = next(n for n in tree.body if isinstance(n, ast.FunctionDef) and n.name == 'reconcile_rotation')
    calls = [n for n in ast.walk(fn) if isinstance(n, ast.Call)]
    assert not any(isinstance(c.func, ast.Attribute) and c.func.attr == 'activate_privileged' for c in calls)

def test_activation_hard_stops():
    tree = ast.parse((ROOT / 'services/chia_rotation_executor.py').read_text())
    fn = next(n for n in tree.body if isinstance(n, ast.FunctionDef) and n.name == 'activate_reserved_rotation')
    assert isinstance(fn.body[1], ast.Raise)  # docstring followed by hard stop

def test_worker_does_not_call_activation():
    tree = ast.parse((ROOT / 'lambda_handlers/executor.py').read_text())
    imports = [n for n in ast.walk(tree) if isinstance(n, ast.ImportFrom)]
    assert all(n.module != 'services.chia_rotation_executor' or all(a.name != 'activate_reserved_rotation' for a in n.names) for n in imports)
