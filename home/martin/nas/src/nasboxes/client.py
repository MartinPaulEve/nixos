"""The commands' side of the API.

The boxes are on one network and the commands are typed anywhere, so what a
command does to a box it asks the API to do (server.py), on the machine
that is on that network. Two things here:

  Api         asks. Looking is a plain GET. Anything that makes something
              happen is a POST signed with this machine's SSH key (auth.py).

  RemoteNas   everything nas.Nas can do, for the status screen and the
              command line, with the API doing all of it but one thing:
              shares are mounted on the machine a command is typed on, and
              that is done here. So a shutdown unmounts the box's shares
              here, then asks the API, which unmounts its own machine's
              before it logs in to the box.

Nothing in this file needs more than Python's own library.
"""

import json
import urllib.error
import urllib.parse
import urllib.request

from .auth import SigningError, sign
from .devices import Box
from .nas import Mounting, Nas, Outcome, Status, WakeError

# How long an answer is waited for, in seconds. Looking is quick. A shutdown
# may first wait on several unmounts and then on a login.
LOOK = 30
ACT = 240


class ApiError(Exception):
    """The API could not be asked, or would not do what it was asked."""


class Api:
    def __init__(self, base, key, send=None):
        """`base` is where the API is (http://animal/nas); `key` the SSH
        private key requests are signed with."""
        self.base = base.rstrip("/")
        self.key = key
        self.host = urllib.parse.urlsplit(self.base).hostname or self.base
        self.send = send or self._send

    def _send(self, method, url, body, timeout):
        """One request over HTTP: gives back the status and the body."""
        request = urllib.request.Request(
            url, data=body, method=method, headers={"Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(request, timeout=timeout) as answer:
                return answer.status, answer.read()
        except urllib.error.HTTPError as answer:
            return answer.code, answer.read()
        except (OSError, ValueError) as problem:
            why = getattr(problem, "reason", None) or problem
            raise ApiError(f"could not reach the API at {self.base}: {why}") from None

    def _ask(self, method, path, expecting, query="", body=None, timeout=LOOK):
        status, said = self.send(method, self.base + path + query, body, timeout)
        try:
            answer = json.loads(said)
        except ValueError:
            answer = None
        if not isinstance(answer, dict):
            raise ApiError(f"what answered at {self.base} is not the API (HTTP status {status})")
        if status == 401:
            raise ApiError(f"the API at {self.base} refused: {answer.get('detail')}")
        if status != 200:
            raise ApiError(f"the API at {self.base} said: {answer.get('detail', status)}")
        if not isinstance(answer.get(expecting), (dict, list)):
            raise ApiError(f"what answered at {self.base} is not the API (no {expecting})")
        return answer[expecting]

    def boxes(self):
        return [
            Box(box["name"], box["mac"], box.get("address"), tuple(box.get("mountpoints", ())))
            for box in self._ask("GET", "/boxes", "boxes")]

    def _statuses(self, probe, names):
        asked = [("probe", probe)] + [("name", name) for name in names or ()]
        return self._ask("GET", "/boxes/status", "statuses", "?" + urllib.parse.urlencode(asked))

    def statuses(self, names=None):
        """Whether each box is on, at what address, and whether ssh answers."""
        return {name: Status(found["on"], found.get("address"), found.get("ssh", False))
                for name, found in self._statuses("full", names).items()}

    def answering(self, names=None):
        """Whether each box answers a ping."""
        return {name: found["on"] for name, found in self._statuses("ping", names).items()}

    def act(self, action, name=None):
        """Wake, shut down, mount or unmount one box, or with no name all
        of them; gives back how it went for each, by name."""
        path = f"/boxes/{urllib.parse.quote(name, safe='')}/{action}" if name else f"/boxes/{action}"
        try:
            proof = sign("POST", path, self.key)
        except SigningError as problem:
            raise ApiError(str(problem)) from None
        return self._ask("POST", path, "results", body=json.dumps(proof).encode(), timeout=ACT)


class RemoteNas:
    def __init__(self, api, lan, slots=None):
        """`lan` and `slots` are this machine's: used for its mounts and
        for nothing else."""
        self.api = api
        self.boxes = api.boxes()
        self.here = Nas(self.boxes, lan, slots=slots)

    def _names(self, boxes):
        return None if boxes is None else [box.name for box in boxes]

    # --- wake -----------------------------------------------------------

    def wake(self, box):
        problem = self.wake_each([box])[box.name]
        if problem is not None:
            raise WakeError(problem)

    def wake_each(self, boxes, every=False):
        """Wake each box; gives back, by name, None or why it could not be.

        `every` says that these are all the boxes there are, which takes
        one request instead of one each.
        """
        problems = {}
        for asked in ([boxes] if every else [[box] for box in boxes]):
            try:
                results = self.api.act("wake", None if every else asked[0].name)
            except ApiError as problem:
                results = {box.name: {"ok": False, "detail": str(problem)} for box in asked}
            problems.update({name: None if result["ok"] else result["detail"]
                             for name, result in results.items()})
        return problems

    # --- status ---------------------------------------------------------

    def statuses(self, boxes=None):
        return self.api.statuses(self._names(boxes))

    def answering(self, boxes=None):
        return self.api.answering(self._names(boxes))

    # --- shares: this machine's own ---------------------------------------

    def shares(self, box):
        return self.here.shares(box)

    def mount(self, box):
        """Mount the box's shares on this machine.

        Whether the box is on is asked of the API: from here its local
        address may well not be reachable at all.
        """
        wanted = [share for share in self.shares(box) if not share.mounted]
        if not wanted:
            return Mounting()
        try:
            on = self.api.answering([box.name])[box.name]
        except ApiError as problem:
            return Mounting(failed=tuple((share.name, str(problem)) for share in wanted))
        return self.here.mount(box, on=on)

    def unmount(self, box):
        return self.here.unmount(box)

    # --- shut down ------------------------------------------------------

    def shut_down(self, box):
        return self.shut_down_each([box])[box.name]

    def shut_down_each(self, boxes, every=False):
        """Shut each box down; gives back an Outcome for each, by name.

        A box's shares are unmounted from this machine first, and a box
        with one that will not unmount is not asked to shut down. A box
        that is off already is left alone, shares and all: unmounting a
        share whose server has gone is a long wait for nothing.
        """
        try:
            answering = self.api.answering([box.name for box in boxes])
        except ApiError as problem:
            return {box.name: Outcome("failed", str(problem)) for box in boxes}

        outcomes, unmounted, going = {}, {}, []
        for box in boxes:
            if not answering.get(box.name):
                outcomes[box.name] = Outcome("already-off")
                continue
            unmounting = self.here.unmount(box)
            unmounted[box.name] = unmounting.done
            if unmounting.failed:
                stuck = "; ".join(f"{name}: {why}" for name, why in unmounting.failed)
                outcomes[box.name] = Outcome(
                    "failed", f"left on, as its shares would not unmount ({stuck})",
                    unmounting.done)
            else:
                going.append(box)

        # One request for the lot, if the lot is what is going: that is, if
        # no box is being left on for the sake of a share stuck here.
        at_once = every and going and len(going) + len(outcomes) == len(boxes) and all(
            outcome.result == "already-off" for outcome in outcomes.values())
        for asked in ([going] if at_once else [[box] for box in going]):
            try:
                results = self.api.act("shutdown", None if at_once else asked[0].name)
            except ApiError as problem:
                results = {}
                why = str(problem)
            else:
                why = "the API did not say how it went"
            for box in asked:
                result = results.get(box.name, {"result": "failed", "detail": why})
                there = tuple(f"{share} (on {self.api.host})" for share in result.get("unmounted", ()))
                outcomes[box.name] = Outcome(
                    result["result"], result.get("detail", ""), unmounted[box.name] + there)
        return {box.name: outcomes[box.name] for box in boxes}
