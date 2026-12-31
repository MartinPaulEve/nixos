"""What is known of each box, kept up to date: the status screen's rows.

Whether a box is on, where it was found, whether its ssh port answers and
which of its shares are mounted on this machine all take a look at the
network or at the machine to find out. The API does not take that look for
each request. This keeps the last answer and brings it up to date on its own:

  - every `every` seconds, by ping alone. A box's ssh port is tried again
    only if the ping says the box has come on or gone off since it was
    last looked at in full: nothing knocks on a port four times a minute
    to learn what it already knows. What is mounted is read afresh each
    time, which costs nothing. A box with no address in the devices file
    is looked for where the neighbour table or its last finding has it,
    and the whole network is searched for it only every few minutes:
    hundreds of packets, which is too many to send four times a minute
    for as long as a box is off;
  - at once, the next time it is asked, after something has been done (a
    wake, a shutdown, a mount) that will have changed the answer;
  - in full, when asked to, searching the network if it has not just been.
"""

import threading
import time
from dataclasses import dataclass

# How long this leaves between two searches of the network, in seconds, when
# it is looking of its own accord. (Asked to look, it is nas.SEARCH_EVERY.)
SEARCH_SELDOM = 300.0


@dataclass(frozen=True)
class Seen:
    """What a look found, and when: each box's Status by name, each box's
    shares by name, and what stopped the shares being looked at, if
    anything did (they are then None: not known, which is not none)."""
    as_of: float
    statuses: dict
    shares: dict | None
    problem: str | None = None


class Watch:
    def __init__(self, nas, every=15.0, clock=time.time):
        self.nas = nas
        self.every = every
        self.clock = clock
        self._seen = None
        self._stale = False
        # One look at a time: two at once would only ask everything twice.
        self._looking = threading.Lock()
        self._stop = threading.Event()
        self._thread = None

    def seen(self, look=False):
        """What is known of the boxes; `look` says to look in full first."""
        if look or self._seen is None:
            self._look(full=True, asked_at=self.clock(), asked=True)
        elif self._stale:
            self._look(full=False, asked_at=self.clock(), asked=True)
        return self._seen

    def touched(self):
        """Something was done to a box: what is known may no longer be so."""
        self._stale = True

    def start(self):
        """Keep looking, every so often, until stopped."""
        self._stop.clear()
        self._thread = threading.Thread(target=self._keep_looking, name="nas-watch", daemon=True)
        self._thread.start()

    def stop(self):
        self._stop.set()
        if self._thread is not None:
            self._thread.join(timeout=10)

    def _keep_looking(self):
        full = True
        while True:
            try:
                self._look(full=full, asked_at=self.clock())
                full = False
            except Exception as problem:  # noqa: BLE001 - whatever went wrong, look again later
                print(f"nas-watch: could not look at the boxes: {problem!r}", flush=True)
            if self._stop.wait(self.every):
                return

    def _look(self, full, asked_at, asked=False):
        # Looking of its own accord, it searches the network seldom.
        search_every = None if asked else SEARCH_SELDOM
        with self._looking:
            before = self._seen
            # Someone else looked while this waited its turn: that will do,
            # unless a look in full is what was asked for.
            if before is not None and before.as_of >= asked_at and not (full or self._stale):
                return
            self._stale = False
            boxes = self.nas.boxes
            if full or before is None:
                statuses = self.nas.statuses(boxes, search_every=search_every)
            else:
                answering = self.nas.answering(boxes, search_every=search_every)
                changed = [box for box in boxes
                           if box.name not in before.statuses
                           or answering[box.name] != before.statuses[box.name].on]
                statuses = {**before.statuses,
                            **(self.nas.statuses(changed, search_every=search_every)
                               if changed else {})}
            try:
                shares, problem = self.nas.shares_of(boxes), None
            except OSError as failure:
                shares, problem = None, str(failure)
            self._seen = Seen(self.clock(), statuses, shares, problem)
