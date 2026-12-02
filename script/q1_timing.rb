# Q1 (timed first run): where the time went, from the Rails development log.
#
#   ruby script/q1_timing.rb "2026-12-01 00:35" [ip] [log/development.log]
#
# Starts at the first GET /api/v1/me at or after the given time (sign-in on the
# phone, app launch on the simulator) and ends when Home asks for the week
# outlook after Approve plan. Each stretch between two requests is labelled:
#
#   you     typing, tapping, reading (everything on the phone's side)
#   picker  account saved → the CSV sent (the system file picker)
#   server  waiting on Rails: import + categorizing, coach follow-ups, plan draft, approve
#
# Only request lines are read (paths and times; no bodies, no financial text).
# Start times are whole seconds, so each stretch is ±1 s; server waits use the
# request's own duration from its Completed line. Pass the phone's IP to
# ignore other devices' requests.
require "time"

from = Time.parse(ARGV[0] || abort("usage: ruby script/q1_timing.rb \"YYYY-MM-DD HH:MM\" [ip] [log]"))
ip = ARGV[1]
log = ARGV[2] || File.expand_path("../log/development.log", __dir__)

Req = Struct.new(:verb, :path, :ip, :at, :ms)
STARTED = /\AStarted (\w+) "([^"?]+)[^"]*" for (\S+) at (.+)\z/
COMPLETED = /\ACompleted \d+ .* in (\d+)ms/
reqs = []
open_reqs = [] # a Completed line belongs to the latest request still open
File.foreach(log, encoding: "UTF-8") do |l|
  l = l.scrub.chomp
  if (m = STARTED.match(l))
    r = Req.new(m[1], m[2], m[3], Time.parse(m[4]), 0)
    open_reqs << r
    reqs << r if r.at >= from && (ip.nil? || r.ip == ip)
  elsif (m = COMPLETED.match(l)) && (r = open_reqs.pop)
    r.ms = m[1].to_i
  end
end

start_i = reqs.index { |r| r.verb == "GET" && r.path == "/api/v1/me" } or abort("no GET /api/v1/me after #{from}")
reqs = reqs[start_i..]
approve_i = reqs.index { |r| r.verb == "POST" && r.path.match?(%r{/plan_proposals/\d+/approve\z}) } or abort("no Approve plan after the start")
end_i = (approve_i + 1...reqs.size).find { |i| reqs[i].path == "/api/v1/outlook/week" } or abort("Home never loaded after Approve")
reqs = reqs[0..end_i]
t0 = reqs[0].at
t_end = reqs[end_i].at + reqs[end_i].ms / 1000.0

# Stretches end at these times: [time, label]. A server wait ends when its
# request (and any categorize calls right after it) finished.
marks = []
n = 0
i = 0
while i <= end_i
  r = reqs[i]
  done = r.at + r.ms / 1000.0
  case [r.verb, r.path]
  in ["POST", "/api/v1/accounts"]
    n += 1
    marks << [r.at, n == 1 ? "you: Make a plan, account form 1" : "you: result, Done for now, account form #{n}"]
  in ["POST", %r{\A/api/v1/accounts/\d+/imports\z}]
    marks << [r.at, "picker: choose CSV #{n}, Import"]
    while (c = reqs[i + 1]) && c.path.end_with?("/transactions/categorize")
      i += 1
      done = c.at + c.ms / 1000.0
    end
    marks << [done, "server: import #{n} + categorizing"]
  in ["POST", "/api/v1/onboarding/follow_ups"]
    marks << [r.at, "you: the result, Continue, questions 1–5"]
    marks << [done, "server: coach follow-ups (AI)"]
  in ["POST", "/api/v1/plan_proposals"]
    marks << [r.at, "you: follow-ups, merchants, Looks good"]
    marks << [done, "server: plan draft (AI)"]
  else
    if i == approve_i
      marks << [r.at, "you: reading the draft, Approve plan"]
      marks << [t_end, "server: approve, Home loads"]
    end
  end
  i += 1
end

totals = Hash.new(0)
puts "Start #{t0.strftime('%H:%M:%S')} (GET /me), end #{reqs[end_i].at.strftime('%H:%M:%S')} (Home)"
prev = t0
marks.each do |at, label|
  secs = at - prev
  prev = at
  totals[label.split(":").first] += secs
  puts format("  %-48s %5.1f s", label, secs)
end
total = t_end - t0
puts format("Total %d min %02d s: you %d s, file picker %d s, waiting on the server %d s",
            total.round / 60, total.round % 60, totals["you"].round, totals["picker"].round, totals["server"].round)
