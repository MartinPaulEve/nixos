"""The status screen: a row for each box, as the API knows it.

    w   wake the selected box
    s   shut the selected box down (asks first)
    m   mount the selected box's shares
    u   unmount them
    r   have the API look again now
    q   quit

Everything in a row comes from the API (client.py): whether the box is on,
the address it was found at, whether its ssh port answers and how many of
its shares are mounted. The API keeps those up to date itself, every
fifteen seconds, and the screen finds nothing out for itself: it asks the
API what it knows, every five seconds and after doing anything, and shows
that, with when the API last looked. r has the API look at every box again
at once, ssh ports and all.

The keys are asked of the API too. Shares are mounted and unmounted on the
machine the API runs on, which is what the Mounted column counts.

Asking the API waits on the network, so each request runs on a thread of
its own and hands what it got back to the screen; the screen itself never
waits.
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

    def __init__(self, nas, refresh_every=5.0):
        super().__init__()
        self.nas = nas
        self.refresh_every = refresh_every
        # Whether the API is being asked, and what was wanted of it in the
        # meantime: None, "rows" (what it knows) or "look" (to look again).
        self._asking = False
        self._wanted = None
        # What the API last said had stopped it looking at something.
        self._problem = None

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
        self._ask()
        # A turn that comes due while the API is still being asked is
        # dropped, not kept for later: another is never far off.
        self.set_interval(self.refresh_every, lambda: self._ask(or_later=False))

    def check_action(self, action, parameters):
        # While a question is up, only its own keys (and quitting) do anything.
        acts = ("wake", "shut_down", "mount", "unmount", "look")
        return not (action in acts and len(self.screen_stack) > 1)

    # --- what the API knows -----------------------------------------------

    def action_look(self):
        """Have the API look at every box again, and show what it finds."""
        self._ask(look=True)

    def _ask(self, look=False, or_later=True):
        """Ask the API what it knows; or if it is being asked, once it has
        answered."""
        if self._asking:
            if look:
                self._wanted = "look"
            elif or_later and self._wanted is None:
                self._wanted = "rows"
            return
        self._asking = True
        self._fetch(look)

    @work(thread=True)
    def _fetch(self, look):
        try:
            seen = self.nas.rows(look=look)
        except (ApiError, OSError, ValueError) as problem:  # the screen outlives a bad answer
            self.call_from_thread(self._fetched, None, f"could not look: {problem}")
        else:
            self.call_from_thread(self._fetched, seen, None)

    def _fetched(self, seen, problem):
        self._asking = False
        if problem is not None:
            self._say(problem)
        else:
            table = self.screen_stack[0].query_one(DataTable)
            for row in seen.rows:
                name = row.box.name
                if name not in table.rows:
                    continue
                state = Text("on", style="bold green") if row.on else Text("off", style="dim")
                table.update_cell(name, "state", state)
                table.update_cell(name, "address", row.address or "not found")
                table.update_cell(name, "ssh", "yes" if row.ssh else ("no" if row.on else ""))
                if row.shares is None:
                    mounted = "?"
                elif row.shares:
                    count = sum(mounted for _, mounted in row.shares)
                    mounted = f"{count} of {len(row.shares)}"
                else:
                    mounted = ""
                table.update_cell(name, "mounted", mounted)
            self.sub_title = f"as of {datetime.fromtimestamp(seen.as_of):%H:%M:%S}"
            # Said when it starts and not every few seconds after: the
            # line is also where a key's outcome is shown.
            if seen.problem and seen.problem != self._problem:
                self._say(seen.problem)
            self._problem = seen.problem
        wanted, self._wanted = self._wanted, None
        if wanted is not None:
            self._ask(look=wanted == "look")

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
        self._say(f"{box.name}: {'mounting' if mount else 'unmounting'} its shares "
                  f"on {self.nas.api.host}…")
        self._mount(box, mount)

    @work(thread=True)
    def _mount(self, box, mount):
        try:
            outcome = self.nas.mount(box) if mount else self.nas.unmount(box)
        except ApiError as problem:
            self.call_from_thread(self._done, f"{box.name}: {problem}")
            return
        said = []
        if outcome.done:
            said.append(f"{'mounted' if mount else 'unmounted'} {', '.join(outcome.done)} "
                        f"on {self.nas.api.host}")
        said += [f"{name}: {why}" for name, why in outcome.failed]
        if not said:
            said = ["its shares are mounted already" if mount else "none of its shares is mounted"]
        self.call_from_thread(self._done, f"{box.name}: {'; '.join(said)}")

    def _done(self, said):
        self._say(said)
        self._ask()
