# SPDX-License-Identifier: AGPL-3.0-or-later
# Copyright (c) 2026 Sillyw0rld
"""Process-owned generation exclusion; no stale directory created by new runs.

The guard file is permanent: never unlink it, since replacing its inode could
let a second process lock a different file while the first still owns its lock.
The kernel releases the lock on normal exit, exceptions, termination or reboot.
Legacy directory locks are refused because their ownership is unknown.
"""
from contextlib import contextmanager
import errno
import os
from pathlib import Path


class GenerationBusy(RuntimeError):
    pass


class GenerationRunning(GenerationBusy):
    """A live generator holds the lock; it frees it when it finishes."""


@contextmanager
def generation_lock(state_dir):
    state_dir = Path(state_dir)
    state_dir.mkdir(parents=True, exist_ok=True)
    legacy = state_dir / 'generation.lock'
    if legacy.exists():
        raise GenerationBusy(
            f'Another generator may own the legacy directory lock {legacy}; '
            'inspect its owner before removing it. New generators do not create this directory.')
    guard = state_dir / 'generation.guard'
    fd = os.open(guard, os.O_RDWR | os.O_CREAT, 0o600)
    with os.fdopen(fd, 'r+b') as stream:
        locked = False
        try:
            if os.name == 'nt':
                import msvcrt
                if os.fstat(stream.fileno()).st_size == 0:
                    stream.write(b'\0')
                    stream.flush()
                stream.seek(0)
                try:
                    msvcrt.locking(stream.fileno(), msvcrt.LK_NBLCK, 1)
                except OSError as error:
                    if error.errno in (errno.EACCES, errno.EAGAIN, errno.EDEADLK):
                        raise GenerationRunning('Another generator is running; try again when it finishes') from error
                    raise
            else:
                import fcntl
                try:
                    fcntl.flock(stream.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
                except BlockingIOError as error:
                    raise GenerationRunning('Another generator is running; try again when it finishes') from error
            locked = True
            # Catch an older generator that acquired its directory while we
            # opened the guard. Updating an installed tool requires no generator
            # to be running; old/new binaries must not run concurrently.
            if legacy.exists():
                raise GenerationBusy(f'Another generator owns a legacy lock: {legacy}')
            yield
        finally:
            if locked:
                if os.name == 'nt':
                    stream.seek(0)
                    msvcrt.locking(stream.fileno(), msvcrt.LK_UNLCK, 1)
                else:
                    fcntl.flock(stream.fileno(), fcntl.LOCK_UN)


def generation_busy(state_dir):
    """Used by staged release apply; an idle guard file is not an active lock."""
    try:
        with generation_lock(state_dir):
            return False
    except GenerationBusy:
        return True
