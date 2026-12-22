# List the runs recorded in build/over-budget. A run is a line
# "<cpu us> <budget us> <command>"; "@ n file:line" names the demand that ran
# the n runs before it.
$1 == "@" { for (i = runs - $2; i < runs; i++) if (i >= 0) demand[i] = $3; next }
{ cpu[runs + 0] = $1; budget[runs + 0] = $2; sub(/^[0-9]+ [0-9]+ /, ""); command[runs++ + 0] = $0 }
END {
  if (!runs) { print "No run went over its CPU budget."; exit }
  print "Runs over their CPU budget (reported, not failures): " runs
  for (i = 0; i < runs; i++)
    printf "  %.1f ms of %g ms: %s%s\n", cpu[i] / 1000, budget[i] / 1000, command[i],
      (i in demand) ? " (" demand[i] ")" : ""
}
