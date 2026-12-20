# Burndown: pulled evidence counts from its original time, or from arrival?

`SPEC.md` §10.4, the evidence log: "`pull` merges logs, keeping each
entry's original time and origin." Next paragraph: "A demand's state at
time *t* is the best evidence logged for its statement by *t*, wherever
it was proved; a proof made on a fork or in another namespace counts from
the moment it existed here."

Evidence: daemon B proves a statement on Monday; daemon A pulls it on
Friday. A's log entry carries Monday (original time). `lemmy burndown`
on A for Wednesday:

* by "best evidence logged … by *t*" with the entry's time, the demand
  was proved on Wednesday, and every pull rewrites past points of the
  report;
* by "from the moment it existed here", it was open on Wednesday, and
  the log needs an arrival time it is not said to keep.

The two clocks are also different daemons' (§10.2 records "by which
daemon" a state was made), so original times from B are ordered against
A's namespace states with nothing relating them.

Options: the report uses arrival time, and the log keeps both; or it
uses original time and says past points may change after a `pull`.
