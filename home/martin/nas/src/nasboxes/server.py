"""The API: everything nas.py can do, asked for over HTTP.

It runs on the one machine that is on the boxes' own network, so that the
commands work from anywhere that can reach that machine.

    GET  /boxes                  the boxes: each as the devices file has it,
                                 and with it whether it is on, the address
                                 it was found at, whether its ssh port
                                 answers and which of its shares are mounted
                                 on this machine. This is what the status
                                 screen shows, and it is kept up to date
                                 here (watch.py), so asking costs nothing:
                                 the answer is what was last seen, and
                                 `as_of` says when. ?look=full looks again
                                 first.
    GET  /boxes/status           which are on, found out there and then
                                 (?probe=ping: by ping alone; ?name=… : only
                                 these)
    GET  /boxes/shares           which of this machine's shares of each box
                                 are mounted, likewise

    POST /boxes/{name}/wake      POST /boxes/wake        (every box)
    POST /boxes/{name}/shutdown  POST /boxes/shutdown
    POST /boxes/{name}/mount     POST /boxes/mount
    POST /boxes/{name}/unmount   POST /boxes/unmount

Looking is open to whoever can reach the API. Anything that makes something
happen (every POST) has to be signed with an SSH key the API knows: see
auth.py. One that is not is answered 401 and does nothing.

A POST that was allowed is answered 200 with how it went for each box, by
name, under "results": `ok` says whether it was done, and the rest says
what was done or why not. That is so whether one box was asked for or all
of them, so that one box failing does not hide how the others went.

Mounting is of the shares on the machine the API runs on. Where they are
mounted is that machine's own business and is not given out.
"""

import json
import os
from concurrent.futures import ThreadPoolExecutor
from contextlib import asynccontextmanager
from typing import Annotated, Literal

from fastapi import Depends, FastAPI, HTTPException, Query, Request
from fastapi.responses import JSONResponse

from .auth import Refused, Verifier
from .devices import UnknownBox, choose, load, load_slots
from .hostmounts import OnHost
from .lan import Lan
from .nas import Nas, WakeError
from .watch import Watch

# A signature made with a post-quantum key is some 5 kB. Nothing a request
# has to carry comes near this.
LARGEST_BODY = 64 * 1024
LISTEN = "127.0.0.1:8377"
# Beside the credentials files of the shares the boxes serve.
DEVICES_FILE = "mounts/.nas_devices.json"
# The machine's private mounts file, which says where each share is mounted
# (modules/nixos/cifs-shares). A slot name in the devices file is looked up
# in it.
MOUNTS_FILE = ".config/nixos/mounts.env"


def _wake(nas, box):
    try:
        nas.wake(box)
    except WakeError as problem:
        return {"ok": False, "detail": str(problem)}
    return {"ok": True, "detail": ""}


def _shut_down(nas, box):
    outcome = nas.shut_down(box)
    return {"ok": outcome.result != "failed", "result": outcome.result,
            "detail": outcome.detail, "unmounted": list(outcome.unmounted)}


def _mounting(outcome):
    return {"ok": not outcome.failed, "done": list(outcome.done),
            "failed": [{"name": name, "why": why} for name, why in outcome.failed]}


ACTIONS = {
    "wake": _wake,
    "shutdown": _shut_down,
    "mount": lambda nas, box: _mounting(nas.mount(box)),
    "unmount": lambda nas, box: _mounting(nas.unmount(box)),
}


def _share(share):
    return {"name": share.name, "known": share.path is not None, "mounted": share.mounted}


def create_app(nas, verifier, refresh_every=15.0):
    """The API. Once it is started (as a server starts it), it looks at the
    boxes every `refresh_every` seconds for as long as it runs."""
    watch = Watch(nas, every=refresh_every)

    @asynccontextmanager
    async def running(app):
        watch.start()
        yield
        watch.stop()

    # No pages of documentation: they fetch their scripts from elsewhere.
    app = FastAPI(title="NAS boxes", docs_url=None, redoc_url=None, lifespan=running)

    @app.exception_handler(OSError)
    def unable(request, problem):
        """This machine could not do its part (its mount helper is not
        there, say). Nothing more was done; the answer says why."""
        return JSONResponse({"detail": str(problem)}, status_code=503)

    def chosen(names):
        try:
            return choose(nas.boxes, names)
        except UnknownBox as problem:
            raise HTTPException(404, str(problem)) from None

    async def proof(request: Request):
        """What the request carries to show who sent it, if anything."""
        body = b""
        async for piece in request.stream():
            body += piece
            if len(body) > LARGEST_BODY:
                return None
        try:
            return json.loads(body)
        except ValueError:
            return None

    def signed(request: Request, proof: Annotated[object, Depends(proof)]):
        try:
            return verifier.check(request.method, request.scope["path"], proof)
        except Refused as refusal:
            raise HTTPException(401, str(refusal)) from None

    def act(action, boxes):
        """Do one thing to each box, all at once, and say how each went."""
        with ThreadPoolExecutor(max_workers=max(len(boxes), 1)) as pool:
            results = dict(zip((box.name for box in boxes),
                               pool.map(lambda box: ACTIONS[action](nas, box), boxes)))
        watch.touched()
        return {"results": results}

    @app.get("/boxes")
    def boxes(look: Literal["full"] | None = None):
        seen = watch.seen(look=look == "full")
        listed = []
        for box in nas.boxes:
            status = seen.statuses[box.name]
            listed.append({
                "name": box.name, "mac": box.mac, "address": box.address,
                "mountpoints": list(box.mountpoints),
                "on": status.on, "local_address": status.address, "ssh": status.ssh,
                "shares": None if seen.shares is None
                else [_share(share) for share in seen.shares[box.name]],
            })
        return {"as_of": seen.as_of, "problem": seen.problem, "boxes": listed}

    @app.get("/boxes/status")
    def status(probe: Literal["full", "ping"] = "full",
               name: Annotated[list[str] | None, Query()] = None):
        asked = chosen(name or [])
        if probe == "ping":
            found = {name: {"on": on} for name, on in nas.answering(asked).items()}
        else:
            found = {name: {"on": status.on, "address": status.address, "ssh": status.ssh}
                     for name, status in nas.statuses(asked).items()}
        return {"statuses": found}

    @app.get("/boxes/shares")
    def shares():
        return {"shares": {name: [_share(share) for share in shares]
                           for name, shares in nas.shares_of().items()}}

    # One path with a box's name in it and one without, for each action.
    # The signature is looked at before the name is: someone who may not
    # act is not told which boxes there are to act on.
    def routes(action):
        @app.post(f"/boxes/{{name}}/{action}", dependencies=[Depends(signed)])
        def one(name: str):
            return act(action, chosen([name]))

        @app.post(f"/boxes/{action}", dependencies=[Depends(signed)])
        def every():
            return act(action, nas.boxes)

    for action in ACTIONS:
        routes(action)

    return app


def nas_here(environ, lan=None):
    """The boxes, and this machine's part in them, as the environment says.

    $NAS_DEVICES_FILE is the devices file and $NAS_MOUNTS_FILE this
    machine's private mounts file; left out, they are where they are in
    martin's home directory. $NAS_MOUNT_SOCKET, if set, is the socket of the
    helper that mounts on the host (hostmounts.py), for when this is in a
    container.
    """
    home = environ.get("HOME", "")
    devices = environ.get("NAS_DEVICES_FILE") or os.path.join(home, DEVICES_FILE)
    mounts = environ.get("NAS_MOUNTS_FILE") or os.path.join(home, MOUNTS_FILE)
    lan = Lan() if lan is None else lan
    if environ.get("NAS_MOUNT_SOCKET"):
        lan = OnHost(lan, environ["NAS_MOUNT_SOCKET"])
    return Nas(load(devices), lan, slots=load_slots(mounts))


def run():
    """Serve the API as the environment says to.

    $NAS_API_SIGNERS is the file of SSH keys that may make something
    happen, and $NAS_API_LISTEN the address and port to listen on. The rest
    is as for nas_here.
    """
    import uvicorn  # not needed by anything that only builds the app

    environ = os.environ
    host, _, port = environ.get("NAS_API_LISTEN", LISTEN).rpartition(":")
    uvicorn.run(create_app(nas_here(environ), Verifier(environ["NAS_API_SIGNERS"])),
                host=host, port=int(port), log_level="info")


if __name__ == "__main__":
    run()
