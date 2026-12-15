"""speedR's timing pass: r-benchmarks' default app with speedR's R command,
run design and configuration environment (see common.py)."""

import functools
import shlex
import subprocess
import sys
import tempfile
from dataclasses import field
from pathlib import Path

import common
import rbench as rb
from bench import Context, Hook, Params, Thermal

# r-benchmarks' own defaults are 3 runs x 5 iterations, 2 of them warm-up.
# On the nodes each of the 4 processes runs R linked at another code layout:
# speedr-node makes one pass of the suite per layout, with --runs 1.
RUN_DESIGN = {"runs": 4, "iterations": 5, "warmups": 1}   # methodology 0.5


class TimingParams(rb.RbenchHarnessParams):
    runs: int = field(default=RUN_DESIGN["runs"], metadata={
        "metavar": "N", "help": "Measure each benchmark in N separate R processes."})
    iterations: int = field(default=RUN_DESIGN["iterations"], metadata={
        "metavar": "N", "help": "Iterations inside each process, warm-up included."})
    warmups: int = field(default=RUN_DESIGN["warmups"], metadata={
        "metavar": "N", "help": "Iterations discarded at the start of each process."})
    config: str = field(default="default", metadata={
        "help": "speedR configuration (configs.toml) whose run-time environment to set."})
    env: str = field(default="", metadata={
        "metavar": "'K=V ...'",
        "help": "More environment for R, the implementation's (impls/<name>/impl.toml)."})
    counters: bool = field(default=sys.platform != "win32", metadata={
        "help": "Count each iteration's instructions and cycles (the harness's RBENCH_COUNTERS; "
                "Linux: user space, macOS: user and kernel; Windows has none). "
                "Without them: --no-counters."})
    high_priority: bool = field(default=False, metadata={
        "help": "Windows: run at High priority, and so R (bench passes the priority class on)."})
    record_failures: bool = field(default=False, metadata={
        "help": "Exit 0 when benchmarks fail: their failures are the result (an implementation "
                "that cannot run them), not the pass's. Without it, as bench: 1."})


@functools.cache
def counters_lib(R: Path) -> str:
    """r-benchmarks' perf/counters.c, built once per pass with R's own C compiler
    (the images have no `cc`; it needs no R headers)."""
    cc = shlex.split(subprocess.run([str(R), "CMD", "config", "CC"], check=True,
                                    capture_output=True, text=True).stdout)
    lib = Path(tempfile.mkdtemp(prefix="speedr-counters-")) / "counters.so"
    subprocess.run([*cc, "-O2", "-shared", "-fPIC", "-o", str(lib),
                    str(Path(rb.__file__).parent / "perf" / "counters.c")], check=True)
    return str(lib)


def run_env(p: TimingParams) -> dict[str, str]:
    """R's environment: the configuration's, then the implementation's, and the
    harness's counters."""
    env = common.config_env(p.config) | dict(kv.split("=", 1) for kv in p.env.split())
    if p.counters:
        env["RBENCH_COUNTERS"] = counters_lib(p.R)
    return env


def command(ctx: Context[Params]) -> list[str]:
    p = ctx.params
    args = [str(rb.BENCHMARKS_FOLDER / ctx.suite / f"{ctx.benchmark}.R"),
            str(p.iterations), str(ctx.data.arg)]
    if p.profile is not None:
        args.append(str(p.profile))
    return common.r_command(p.R, rb.BENCHMARKS_FOLDER / "harness.R", args)


class HighPriority(Hook):
    """The driver at High priority, on Windows, when asked (--high-priority).
    `start /high` cannot do it: the environment's python.exe is a launcher, and
    the interpreter it starts runs at Normal."""

    def __init__(self, on: bool) -> None:
        self.on = on

    def setup(self, benchmark) -> None:
        if self.on and sys.platform == "win32":
            import ctypes
            from ctypes import wintypes
            k = ctypes.WinDLL("kernel32")
            k.GetCurrentProcess.restype = wintypes.HANDLE
            k.SetPriorityClass.argtypes = [wintypes.HANDLE, wintypes.DWORD]
            k.SetPriorityClass(k.GetCurrentProcess(), 0x80)   # HIGH_PRIORITY_CLASS


# CPU temperature and throttling around every execution: samples cpu_temp_max
# and cpu_throttle, flagged `suspect` when the CPU throttled or ran near its limit
THERMAL = Thermal()

APP = (
    rb.DEFAULT_APP.with_params(TimingParams)
    .with_command(command, override=True)
    .with_filter(common.kept)
    .with_env(lambda ctx: run_env(ctx.params))
    .with_hook(lambda ctx: HighPriority(ctx.params.high_priority))
    .with_hook(THERMAL)
    .with_metric(THERMAL)
)

if __name__ == "__main__":
    report = APP.main(exit_on_failure=False)
    sys.exit(1 if report.failures and "--record-failures" not in sys.argv[1:] else 0)
