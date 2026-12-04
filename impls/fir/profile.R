# speedR, implementation fir: sourced by the harness before the benchmark.
# FIŘ's own benchmark profile (benchmarks/fir-profile.R in r-compile-server)
# in speedR's harness. After setup(), rbench_prepare() starts a compile server
# on the helper CPUs (impl.toml: helpers), connects rsh to it and switches
# tiering on: GNU R's JIT at level 2, rsh's at 10 calls per tier. It then warms
# up as FIŘ's driver does, with 50 calls of execute(size), each after a forced
# GC as the harness does. FIŘ must have settled by then, its last 11 calls
# quiet (execute() optimised before and after, no new compile request, none
# pending), or the benchmark fails. GNU R's JIT is then switched off and the
# harness's iterations run as for every implementation. Compile activity during
# them, or execute() leaving the optimised tier, fails the benchmark after
# them. The server dies with R.
local({
  threshold <- 10L
  warmups <- 50L

  status <- compiler::cmpfun(getFromNamespace("rsh_fir_status", "rsh"))
  drain <- compiler::cmpfun(rsh::rsh_fir_drain)
  tier <- compiler::cmpfun(rsh::rsh_jit_tier)
  settled <- NULL
  server_log <- NULL

  fail <- function(...) {
    if (!is.null(server_log) && file.exists(server_log)) {
      message("compile server log:")
      writeLines(readLines(server_log, warn = FALSE), stderr())
    }
    stop(..., call. = FALSE)
  }

  # the server, in R_HOME/fir (impls/fir/build.sh), on the helper CPUs; a
  # shell beside it kills it when R exits. It compiles its C with GCC 14, as
  # FIŘ is built (build.sh), with its own flags. R runs without a PATH (bench
  # gives it its own environment): the server gets one, its JDK first
  start_server <- function() {
    cpus <- Sys.getenv("SPEEDR_HELPER_CPUS")
    if (!nzchar(cpus)) fail("no SPEEDR_HELPER_CPUS: FIŘ's compile server needs CPUs beside R's")
    root <- file.path(R.home(), "fir")
    server_log <<- tempfile("fir-server-", fileext = ".log")
    classpath <- paste(file.path(root, "server", c("classes", "lib/*")), collapse = ":")
    script <- sprintf(paste(
      "cd %s && PATH=$PWD/bin:/usr/local/bin:/usr/bin:/bin CC=gcc-14 R_BIN=%s bin/java -Djava.io.tmpdir=%s -cp %s org.prlprg.server.CompileServer --port 0 > %s 2>&1 &",
      "j=$!; while kill -0 %d 2>/dev/null && kill -0 $j 2>/dev/null; do sleep 1; done; kill $j 2>/dev/null"),
      shQuote(root), shQuote(file.path(R.home(), "bin", "R")), shQuote(tempdir()), shQuote(classpath),
      shQuote(server_log), Sys.getpid())
    system(paste("taskset -c", cpus, "sh -c", shQuote(script)), wait = FALSE)
    deadline <- Sys.time() + 120
    repeat {
      ready <- if (file.exists(server_log)) grep("^RCS_READY [0-9]+$", readLines(server_log, warn = FALSE), value = TRUE)
      if (length(ready)) return(as.integer(sub("RCS_READY ", "", ready[[1L]])))
      if (Sys.time() > deadline) fail("FIŘ's compile server did not start within 120 s")
      Sys.sleep(0.1)
    }
  }

  verify <- compiler::cmpfun(function() {
    if (is.null(settled) || !identical(status(), settled) ||
        tier(.GlobalEnv$execute) != "optimized")
      fail("FIŘ compilation activity during measurement")
  })

  prepare <- function() {
    if (typeof(.GlobalEnv$execute) != "closure")
      stop("Expected the benchmark to define an execute closure", call. = FALSE)
    if (!is.function(.GlobalEnv$iterate) || !identical(names(formals(.GlobalEnv$iterate)), c("name", "size", "iters")))
      stop("the harness's iterate(name, size, iters) is not there: update impls/fir/profile.R", call. = FALSE)
    size <- get("size", envir = parent.frame())   # prepare(name, size)'s, in the harness

    rsh::rsh_fir_connect("127.0.0.1", start_server())
    compiler::enableJIT(2L)
    rsh::rsh_jit_enable(threshold)

    quiet <- 0L
    before <- NULL
    before_tier <- NULL
    for (completed in 0:warmups) {
      gc()
      drain()
      after <- status()
      after_tier <- tier(.GlobalEnv$execute)
      if (after[["failed"]] != 0) fail("FIŘ compilation or code load failed during warmup")
      if (identical(before_tier, "optimized") && after_tier == "optimized" &&
          identical(after, before) && after[["outstanding"]] == 0) {
        quiet <- quiet + 1L
      } else {
        quiet <- 0L
      }
      if (completed == warmups) break
      before <- after
      before_tier <- after_tier
      .GlobalEnv$execute(size)
    }
    if (quiet <= threshold)
      fail(sprintf("FIŘ did not settle after %d warmup calls (tier %s)", warmups, after_tier))
    compiler::enableJIT(0L)
    settled <<- after

    # the harness's iterations, then the check that FIŘ stayed as it settled
    iterate <- .GlobalEnv$iterate
    assign("iterate", function(name, size, iters) {
      iterate(name, size, iters)
      verify()
    }, envir = globalenv())
  }

  assign("rbench_prepare", prepare, envir = globalenv())
})
