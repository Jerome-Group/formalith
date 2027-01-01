let pythonReceiptDriver = #"""
import importlib.metadata
import json
import os
from pathlib import Path
import platform
import sys

def versions(*packages):
    values = {"python": platform.python_version()}
    for package in packages:
        try:
            values[package] = importlib.metadata.version(package)
        except importlib.metadata.PackageNotFoundError:
            pass
    return values

def write_receipt(path, receipt):
    temporary = path.with_suffix(".tmp")
    temporary.write_text(json.dumps(receipt, ensure_ascii=True), encoding="utf-8")
    os.replace(temporary, path)

def report_failure(path, receipt, error):
    message = str(error)
    if isinstance(error, ModuleNotFoundError):
        message += ". Install the package in the configured mathematics environment."
    receipt["error"] = f"{type(error).__name__}: {message}"[-8192:]
    write_receipt(path, receipt)

"""#

let calculatorDriver = pythonReceiptDriver + #"""

import ast
import math
import operator

source = Path(sys.argv[1]).read_text(encoding="utf-8").strip().replace("^", "**")
receipt_path = Path(sys.argv[2])
receipt = {"versions": versions("sympy")}

try:
    import sympy as sp
    names = {\#(CalculatorLanguage.sympyNames)}
    functions = {key: getattr(sp, value) for key, value in names.items()}
    functions["coeff"] = lambda expr, x, n: sp.Poly(expr, x).nth(n)
    constants = {\#(CalculatorLanguage.sympyConstants)}
    operations = {ast.Add: operator.add, ast.Sub: operator.sub,
                  ast.Mult: operator.mul, ast.Div: operator.truediv, ast.Pow: operator.pow,
                  ast.Mod: operator.mod, ast.FloorDiv: operator.floordiv}
    tree = ast.parse(source, mode="eval")
    outer = {}
    shared = {}
    values = {}
    size = sum(1 for _ in ast.walk(tree))
    if size > 400:
        # A group of component checks often repeats a long exact formula.
        # Keep the single-expression limit and charge each reused value once.
        if (not isinstance(tree.body, ast.List) or size > 1600 or len(tree.body.elts) > 16
                or any(sum(1 for _ in ast.walk(item)) > 398 for item in tree.body.elts)):
            raise ValueError("Expression has too many operations.")

        seen = set()
        def cost(node):
            if isinstance(node, (ast.Call, ast.BinOp, ast.UnaryOp)):
                # Parsed float values can coincide despite different decimal digits.
                key = (type(node), ast.get_source_segment(source, node))
                shared[node] = key
                if key in seen:
                    return 1
                seen.add(key)
            return 1 + sum(cost(child) for child in ast.iter_child_nodes(node))

        if cost(tree) > 400:
            raise ValueError("Expression has too many operations.")

    def evaluate(node):
        key = shared.get(node)
        if key is None:
            return compute(node)
        if key not in values:
            values[key] = compute(node)
        return values[key]

    def compute(node):
        if isinstance(node, ast.Constant):
            if type(node.value) is int:
                return sp.Integer(node.value)
            if type(node.value) is float and math.isfinite(node.value):
                literal = ast.get_source_segment(source, node).replace("_", "")
                return sp.Rational(literal)
        if isinstance(node, ast.Name) and node.id.isascii() and node.id[0].isalpha():
            return constants.get(node.id, sp.Symbol(node.id))
        if isinstance(node, (ast.List, ast.Tuple)):
            values = [evaluate(item) for item in node.elts]
            return tuple(values) if isinstance(node, ast.Tuple) else values
        if isinstance(node, ast.UnaryOp) and type(node.op) in (ast.UAdd, ast.USub):
            value = evaluate(node.operand)
            return value if isinstance(node.op, ast.UAdd) else -value
        if isinstance(node, ast.BinOp) and type(node.op) in operations:
            left, right = evaluate(node.left), evaluate(node.right)
            if isinstance(node.op, ast.Pow) and getattr(right, "is_number", False):
                if right.is_real is True and bool(abs(right) > 10000):
                    raise ValueError("Exponent exceeds the calculator limit.")
            if isinstance(left, (list, tuple)) or isinstance(right, (list, tuple)):
                raise ValueError("Use lists and tuples only as function arguments.")
            return operations[type(node.op)](left, right)
        if isinstance(node, ast.Call) and isinstance(node.func, ast.Name) and not node.keywords:
            function = functions.get(node.func.id)
            if function is not None:
                args = [evaluate(arg) for arg in node.args]
                if node.func.id in ("factorial", "binomial", "N") and any(
                    getattr(arg, "is_Integer", False) and abs(arg) > 10000 for arg in args
                ):
                    raise ValueError("Function argument exceeds the calculator limit.")
                if node is tree.body:
                    outer.update(name=node.func.id, args=args)
                return function(*args)
        raise ValueError("Use mathematical expressions and supported named functions.")

    value = evaluate(tree.body)
    plain, latex = sp.sstr(value), sp.latex(value)
    if len(plain) + len(latex) > 262144:
        raise ValueError("Result exceeds the calculator display limit.")
    def typeset_operation(name, args):
        notation = {"integrate": sp.Integral, "diff": sp.Derivative,
                    "summation": sp.Sum, "product": sp.Product,
                    "det": sp.Determinant, "binomial": sp.binomial}
        if name in notation:
            formal = notation[name](*args, evaluate=False) if name in ("diff", "binomial") else notation[name](*args)
            left = sp.latex(formal)
            if left != latex:
                return left + " = " + latex
        if name == "solve" and len(args) == 2 and isinstance(args[0], sp.Equality):
            left = sp.latex(args[0])
            if isinstance(args[1], sp.Symbol) and isinstance(value, list) and value and all(isinstance(x, sp.Expr) for x in value):
                roots = ", ".join(sp.latex(root) for root in value)
                return left + r" \quad\Longrightarrow\quad " + sp.latex(args[1]) + r" \in \left\{" + roots + r"\right\}"
        if name == "coeff" and len(args) == 3:
            return r"\left[" + sp.latex(args[1] ** args[2]) + r"\right]\left(" + sp.latex(args[0]) + r"\right) = " + latex
        if name in ("factor", "expand", "simplify", "cancel", "apart") and len(args) == 1:
            left = sp.latex(args[0])
            if left != latex:
                return left + r" \quad\longrightarrow\quad " + latex
        return None

    if outer:
        try:
            work = typeset_operation(**outer)
            if work and len(work) < 8192:
                receipt["work"] = work
        except (TypeError, ValueError, AttributeError, NotImplementedError):
            pass

    class Script(ast.NodeTransformer):
        def visit_Call(self, node):
            args = [self.visit(arg) for arg in node.args]
            if node.func.id == "coeff":
                poly = ast.Call(ast.Attribute(ast.Name("sp", ast.Load()), "Poly", ast.Load()), args[:2], [])
                return ast.Call(ast.Attribute(poly, "nth", ast.Load()), [args[2]], [])
            name = names[node.func.id]
            return ast.Call(ast.Attribute(ast.Name("sp", ast.Load()), name, ast.Load()), args, [])

        def visit_Constant(self, node):
            if type(node.value) is int:
                return ast.Call(ast.Attribute(ast.Name("sp", ast.Load()), "Integer", ast.Load()), [node], [])
            literal = ast.get_source_segment(source, node).replace("_", "")
            return ast.Call(ast.Attribute(ast.Name("sp", ast.Load()), "Rational", ast.Load()), [ast.Constant(literal)], [])

        def visit_Name(self, node):
            if node.id in constants:
                return ast.Attribute(ast.Name("sp", ast.Load()), node.id, ast.Load())
            return ast.Call(ast.Attribute(ast.Name("sp", ast.Load()), "Symbol", ast.Load()), [ast.Constant(node.id)], [])

    expression = ast.unparse(Script().visit(tree))
    script = "import sympy as sp\n\nresult = " + expression + "\nprint(sp.sstr(result))\n"
    receipt.update(value=plain, latex=latex, script=script)
    write_receipt(receipt_path, receipt)
except Exception as error:
    report_failure(receipt_path, receipt, error)
    raise
"""#

let scriptDriver = pythonReceiptDriver + #"""

import runpy
import traceback

source, receipt_path, output = map(Path, sys.argv[1:4])
language = sys.argv[4]
receipt = {"versions": versions("sympy", "numpy", "scipy", "matplotlib")}
write_receipt(receipt_path, receipt)
os.environ["FORMALITH_OUTPUT_DIR"] = str(output)
os.environ["MPLBACKEND"] = "Agg"
sys.argv = [str(source)]
sys.path.insert(0, str(Path.cwd()))
failure = None
try:
    if language == "sage":
        import sage.all
        from sage.env import SAGE_VERSION
        from sage.repl.preparse import preparse_file
        receipt["versions"]["sage"] = SAGE_VERSION
        namespace = {"__name__": "__main__", "__file__": str(source)}
        exec("from sage.all import *", namespace)
        exec(compile(preparse_file(source.read_text(encoding="utf-8")), str(source), "exec"), namespace)
    else:
        runpy.run_path(str(source), run_name="__main__")
except SystemExit as error:
    if error.code not in (0, None):
        failure = error
        traceback.print_exc()
except BaseException as error:
    failure = error
    traceback.print_exc()
finally:
    try:
        pyplot = sys.modules.get("matplotlib.pyplot")
        if pyplot is not None:
            for number in pyplot.get_fignums()[:32]:
                candidate = output / f"figure-{number}.png"
                if candidate.exists() or candidate.is_symlink():
                    continue
                pyplot.figure(number).savefig(candidate, dpi=150)
    except Exception as error:
        if failure is None:
            failure = error
        traceback.print_exc()
    if failure is not None:
        report_failure(receipt_path, receipt, failure)
    else:
        write_receipt(receipt_path, receipt)
if failure is not None:
    sys.exit(1)
"""#

let notebookDriver = pythonReceiptDriver + #"""

import math
import re

source, output, receipt_path = map(Path, sys.argv[1:4])
requested_kernel = sys.argv[4]
timeout = math.ceil(float(sys.argv[5]))
receipt = {"versions": versions("nbclient", "nbformat", "jupyter_client", "ipykernel", "sympy", "matplotlib")}
write_receipt(receipt_path, receipt)
notebook = None
client = None

def save_snapshot(**kwargs):
    if notebook is not None:
        temporary = output.with_suffix(".tmp")
        nbformat.write(notebook, temporary)
        os.replace(temporary, output)

try:
    import nbformat
    from nbclient import NotebookClient
    from jupyter_client import KernelManager
    from jupyter_client.kernelspec import KernelSpec, KernelSpecManager

    class ConfiguredPython(KernelSpecManager):
        def get_kernel_spec(self, kernel_name):
            if kernel_name == "python3":
                return KernelSpec(
                    argv=[sys.executable, "-m", "ipykernel_launcher", "-f", "{connection_file}"],
                    display_name="Python 3", language="python"
                )
            return super().get_kernel_spec(kernel_name)

    notebook = nbformat.read(source, as_version=4)
    nbformat.validate(notebook)
    for cell in notebook.cells:
        if cell.cell_type == "code":
            cell.outputs = []
            cell.execution_count = None
    kernel = requested_kernel or notebook.metadata.get("kernelspec", {}).get("name") or "python3"
    if not isinstance(kernel, str) or re.fullmatch(r"[A-Za-z0-9._-]{1,128}", kernel) is None:
        raise ValueError("Invalid notebook kernel name.")
    receipt["kernel"] = kernel
    write_receipt(receipt_path, receipt)

    specs = ConfiguredPython()
    provisioner = specs.get_kernel_spec(kernel).metadata.get("kernel_provisioner", {})
    if provisioner.get("provisioner_name", "local-provisioner") != "local-provisioner":
        raise ValueError("The notebook kernel must use a local provisioner.")
    manager = KernelManager(kernel_name=kernel, kernel_spec_manager=specs)
    client = NotebookClient(
        notebook, km=manager, kernel_name=kernel, timeout=timeout,
        resources={"metadata": {"path": str(Path.cwd())}}, shutdown_kernel="immediate",
        on_cell_executed=save_snapshot, on_cell_error=save_snapshot
    )
    client.execute(cleanup_kc=True)
    save_snapshot()
except Exception as error:
    if client is not None:
        save_snapshot()
    report_failure(receipt_path, receipt, error)
    raise
"""#
