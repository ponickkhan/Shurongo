#!/bin/sh
# Synthetic logs for a manual test in three fresh terminals. No network or credentials.
set -eu
case "${1:-}" in
  api-01)
    printf '%s\n' '02:14:03 INFO job-8472 Invoice requested' '02:14:04 INFO job-8472 Queued for delivery'
    ;;
  worker-01)
    printf '%s\n' '02:14:05 INFO job-8472 Attempt 1 started' '02:14:10 ERROR job-8472 SMTP timeout' 'Retry scheduled in 5 seconds'
    ;;
  worker-02)
    delay=${2:-20}
    case "$delay" in *[!0-9]*) exit 2 ;; esac
    printf 'Waiting %s seconds for a simulated retry…\n' "$delay"
    sleep "$delay"
    printf '%s\n' '02:14:15 INFO job-8472 Attempt 2 started' '02:14:16 OK job-8472 Invoice sent'
    ;;
  *) echo 'Usage: sh Tests/FollowFixture.sh api-01|worker-01|worker-02 [delay in seconds]' >&2; exit 2 ;;
esac
