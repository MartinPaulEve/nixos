"""The status screen: a row for each box, kept up to date.

    w   wake the selected box
    s   shut the selected box down (asks first)
    m   mount the selected box's shares
    u   unmount them
    r   look again now
    q   quit

There are two ways of looking. A full look, at the start and for r, tries
each box's ssh port as well as whether it is on. A glance, every fifteen
seconds and after waking or shutting a box down, only pings: a box is looked
at in full again only if the ping says it has come on or gone off since its
row was last filled in. Either way, how many of each box's shares are
mounted is read afresh: that is a look at this machine, not at the network.

Looking at the boxes, waking one and shutting one down are all asked of the
API (client.py) and wait on the network, so each runs on a thread of its own
and hands what it found back to the screen; the screen itself never waits.
The shares are this machine's own: m and u mount and unmount them here.
"""

from datetime import datetime
from typing import ClassVar

from rich.text import Text
from textual import work
from textual.app import App
from textual.binding import Binding
from textual.containers import Vertical
from textual.screen import ModalScreen
from textual.widgets import DataTable, Footer, Header, Static

from .client import ApiError
from .nas import WakeError


class Confirm(ModalScreen):
    """A question, with what answers it written underneath."""

    BINDINGS: ClassVar[list] = [
        Binding("y,Y", "answer(True)", "Yes"),
        # q too: with a question up, it should take the question away, not
        # the whole screen.
        Binding("n,N,escape,q", "answer(False)", "No"),
    ]
    # Each piece is as wide as its text. Left at the default, which shares
    # out the width of a box that is itself only as wide as what it holds,
    # the text gets no width at all and the box is drawn empty.
    DEFAULT_CSS = """
    Confirm { align: center middle; }
    Confirm > Vertical {
        width: auto; height: auto; padding: 1 3;
        border: round $warning; background: $surface;
    }
    Confirm Static { width: auto; height: auto; }
    Confirm #answers { margin-top: 1; color: $text-muted; }
    """

    def __init__(self, question, yes, no):
        super().__init__()
        self.question = question
        self.yes = yes
        self.no = no

    def compose(self):
        with Vertical():
            yield Static(self.question, markup=False)
            yield Static(f"y to {self.yes}, n to {self.no}", id="answers", markup=False)

    def action_answer(self, yes):
        self.dismiss(yes)


class StatusApp(App):
    TITLE = "NAS boxes"
    ENABLE_COMMAND_PALETTE = False
    BINDINGS: ClassVar[list] = [
        Binding("w", "wake", "Wake"),
        Binding("s", "shut_down", "Shut down"),
        Binding("m", "mount", "Mount"),
        Binding("u", "unmount", "Unmount"),
        Binding("r", "look", "Look again"),
        Binding("q", "quit", "Quit"),
    ]
    CSS = """
    DataTable { height: 1fr; }
    #message { height: auto; min-height: 1; padding: 0 1; color: $text-muted; }
    """

    def __init__(self, nas, refresh_every=15.0):
        super().__init__()
        self.nas = nas
        self.refresh_every = refresh_every
        # Whether a look or a glance is under way, and what was asked for
        # in the meantime: None, "glance" or "look".
        self._looking = False
        self._wanted = None
        # Whether each box was on when its row was last filled in.
        self._shown = {}

    def compose(self):
        yield Header()
        yield DataTable(cursor_type="row", zebra_stripes=True)
        yield Static("", id="message", markup=False)
        yield Footer()

    def on_mount(self):
        table = self.query_one(DataTable)
        for key, label in (("name", "Box"), ("state", "State"), ("address", "Local address"),
                           ("ssh", "SSH"), ("mounted", "Mounted"), ("mac", "MAC address")):
            table.add_column(label, key=key)
        for box in self.nas.boxes:
            table.add_row(box.name, "…", box.address or "", "", "", box.mac, key=box.name)
        table.focus()
        self.action_look()
        # A glance that comes due while the screen is still looking is
        # dropped, not kept for later: another is never far off.
        self.set_interval(self.refresh_every, lambda: self._glance(or_later=False))

    def check_action(self, action, parameters):
        # While a question is up, only its own keys (and quitting) do anything.
        acts = ("wake", "shut_down", "mount", "unmount", "look")
        return not (action in acts and len(self.screen_stack) > 1)

    # --- looking --------------------------------------------------------

    def action_look(self):
        """Look at every box in full, or if busy, once that is done."""
        if self._looking:
            self._wanted = "look"
            return
        self._looking = True
        self._look()

    def _glance(self, or_later=True):
        """Ping every box, and look in full at any that has changed."""
        if self._looking:
            if or_later and self._wanted is None:
                self._wanted = "glance"
            return
        self._looking = True
        self._look(dict(self._shown))

    @work(thread=True)
    def _look(self, shown=None):
        """A full look at every box; or, given what is shown, a glance."""
        try:
            if shown is None:
                statuses = self.nas.statuses()
            else:
                answering = self.nas.answering()
                changed = [box for box in self.nas.boxes
                           if answering[box.name] != shown.get(box.name)]
                statuses = self.nas.statuses(changed) if changed else {}
            shares = {box.name: self.nas.shares(box) for box in self.nas.boxes}
        except (ApiError, OSError, ValueError) as problem:  # the screen outlives a bad look
            self.call_from_thread(self._looked, None, None, f"could not look: {problem}")
        else:
            self.call_from_thread(self._looked, statuses, shares, None)

    def _looked(self, statuses, shares, problem):
        self._looking = False
        if problem is not None:
            self._say(problem)
        else:
            table = self.screen_stack[0].query_one(DataTable)
            for name, found in shares.items():
                count = sum(share.mounted for share in found)
                table.update_cell(name, "mounted", f"{count} of {len(found)}" if found else "")
            for name, status in statuses.items():
                self._shown[name] = status.on
                state = Text("on", style="bold green") if status.on else Text("off", style="dim")
                table.update_cell(name, "state", state)
                table.update_cell(name, "address", status.address or "not found")
                table.update_cell(name, "ssh", "yes" if status.ssh else ("no" if status.on else ""))
            self.sub_title = f"as of {datetime.now():%H:%M:%S}"
        wanted, self._wanted = self._wanted, None
        if wanted == "look":
            self.action_look()
        elif wanted == "glance":
            self._glance()

    # --- doing ----------------------------------------------------------

    def _selected(self):
        table = self.screen_stack[0].query_one(DataTable)
        if not 0 <= table.cursor_row < len(self.nas.boxes):
            return None
        return self.nas.boxes[table.cursor_row]

    def _say(self, text):
        self.screen_stack[0].query_one("#message", Static).update(text)

    def action_wake(self):
        box = self._selected()
        if box is not None:
            self._say(f"{box.name}: sending a wake-up packet…")
            self._wake(box)

    @work(thread=True)
    def _wake(self, box):
        try:
            self.nas.wake(box)
        except WakeError as problem:
            said = f"{box.name}: no wake-up packet could be sent: {problem}"
        else:
            said = f"{box.name}: wake-up packet sent; it takes a while to start"
        self.call_from_thread(self._done, said)

    def action_shut_down(self):
        box = self._selected()
        if box is None:
            return

        def answered(yes):
            if yes:
                self._say(f"{box.name}: logging in to shut it down…")
                self._shut_down(box)
            else:
                self._say(f"{box.name}: left on")

        self.push_screen(
            Confirm(f"Shut {box.name} down?", yes="shut it down", no="leave it on"), answered)

    @work(thread=True)
    def _shut_down(self, box):
        outcome = self.nas.shut_down(box)
        if outcome.result == "shutting-down":
            said = "shutting down"
        elif outcome.result == "already-off":
            said = "already off"
        else:
            said = f"could not be shut down: {outcome.detail}"
        if outcome.unmounted:
            said = f"unmounted {', '.join(outcome.unmounted)}; {said}"
        self.call_from_thread(self._done, f"{box.name}: {said}")

    def action_mount(self):
        self._mounting(mount=True)

    def action_unmount(self):
        self._mounting(mount=False)

    def _mounting(self, mount):
        box = self._selected()
        if box is None:
            return
        if not box.mountpoints:
            self._say(f"{box.name}: has no mountpoints in the devices file")
            return
        self._say(f"{box.name}: {'mounting' if mount else 'unmounting'} its shares…")
        self._mount(box, mount)

    @work(thread=True)
    def _mount(self, box, mount):
        outcome = self.nas.mount(box) if mount else self.nas.unmount(box)
        said = []
        if outcome.done:
            said.append(f"{'mounted' if mount else 'unmounted'} {', '.join(outcome.done)}")
        said += [f"{name}: {why}" for name, why in outcome.failed]
        if not said:
            said = ["its shares are mounted already" if mount else "none of its shares is mounted"]
        self.call_from_thread(self._done, f"{box.name}: {'; '.join(said)}")

    def _done(self, said):
        self._say(said)
        self._glance()
