# How VitalWatch and Triage share information (test version, format 1)

PTech VitalWatch was called PTech Care Link. The folder, the file names and the `ptech-carelink` format mark keep the old name, so nothing Triage reads or writes changes.

These are small JSON files on the customer's PC, in `C:\ProgramData\PTech Care Link\Shared`. The files themselves never go over the internet.
VitalWatch makes the folder. If it is not there, Triage writes nothing on the PC.
Once Triage connects it (`enroll.json` below), VitalWatch also sends its warnings and Get Help messages to the shop's Front Desk; that is described in Front Desk's `WATCH-LINK.md`.

## VitalWatch to Triage: `carelink.json`

| Field | Meaning |
|---|---|
| `format`, `v` | `ptech-carelink`, `1`. Anything else is ignored. |
| `pc_id` | A random number for this VitalWatch install. Front Desk can use the same one later. |
| `updated` | Seconds since 1970 (UTC), like all times here. |
| `warnings` | `kind`, `title`, `count`, `first`, `last`, `sample` (made with a test button). |

Heat and full memory are listed only after 3 times in 7 days. That limit is a suggestion. The others are listed the first time.

Only these seven kinds are listed: `cpu_hot`, `gpu_hot`, `memory_full`, `drive_failing`, `antivirus_off`, `threat_found`, `remote_access`.
VitalWatch's newer warnings go to Front Desk only, because Triage refuses the whole file for a kind it does not know. Add them here after Triage learns them.

## Triage to VitalWatch: `visits\<time>-<id>.json`, one for each time Send is pressed

| Field | Meaning |
|---|---|
| `format`, `v`, `id`, `at`, `by` | `ptech-visit`, `1`, the visit's own id, the time, the Triage version. |
| `pc_id` | Copied from `carelink.json`. VitalWatch ignores a visit for another PC. |
| `status` | `ok`, `info`, `warn` or `crit`. |
| `note` | What the technician typed for the customer. |
| `did`, `found`, `checked` | What was done, what still needs work, what was fine. Wording from Triage's customer report. |
| `sample` | Made with Triage's demo data. |

## Triage to VitalWatch: `enroll.json`, connecting this PC to Front Desk

Triage writes it at the shop, right after it installs VitalWatch, with a key Front Desk made for this one PC (Front Desk's `TRIAGE-LINK.md`, steps 5 to 8).

| Field | Meaning |
|---|---|
| `format`, `v` | `ptech-watch-enroll`, `1`. Anything else is thrown away. |
| `url` | Front Desk's address, `https://...`. It must be exactly the address built into VitalWatch (`FRONT_DESK` in `shoplink.py`), or the file is thrown away. |
| `watchKey` | 64 lowercase letters and numbers. This PC's own key for Front Desk. |
| `pc_id` | Copied from `carelink.json`. A file for another `pc_id` is left alone, for the VitalWatch of another Windows account on the same PC. |

VitalWatch looks for it when it starts and every 30 seconds. It tries the key with Front Desk first, and only if Front Desk accepts it does it keep it,
locked with Windows (DPAPI, this Windows account only), in its own folder. Then it deletes the file. If it can't delete it, it never reads that file again.
With no internet at that moment the file stays and is tried again. The window then says "Connected to Perrone Technologies".
Every call VitalWatch makes to Front Desk carries its `pc_id`; Front Desk accepts the key only with the `pc_id` it was made for,
and only from VitalWatch's first hello on (before that the key is "waiting", and it expires after 24 hours).

## VitalWatch to Triage: `enroll-result.json`, what became of `enroll.json`

Written each time VitalWatch decides about an `enroll.json` meant for its `pc_id` (none for a file meant for another `pc_id`). Never holds the key.

| Field | Meaning |
|---|---|
| `format`, `v` | `ptech-watch-enroll-result`, `1`. |
| `pc_id` | This VitalWatch's number. |
| `state`, `ok` | `connected` (`ok` true), `refused` (the file was thrown away), or `retrying` (Front Desk didn't answer; the file stays and is tried again). |
| `reason` | Why, in words, for `refused` and `retrying`. Empty when connected. |
| `at` | Seconds since 1970. |

Triage still treats only Front Desk's own answer (`GET /api/link/watch/<pc_id>` → `connected`) as success, because anyone using the PC could write this file too.

Why it is safe enough, and what is left (anyone who uses the PC can write to this folder):

- **A file pointing somewhere else does nothing.** VitalWatch only ever talks to the one Front Desk address built into it. The address in the file
  only has to match it. So nobody can make VitalWatch send warnings or messages to their own server.
- **A made-up key can't cut a working connection**, because the new key replaces the old one only after Front Desk accepts it.
- **Someone else's key does nothing here.** Front Desk ties each key to one `pc_id`, so a key from another customer's PC planted in this file is
  turned away, and nothing can land on the wrong customer.
- **Left:** the file sits in this folder for up to 30 seconds, and `pc_id` is in `carelink.json` next to it, so someone using the PC at that moment
  could copy both. With them they could send fake warnings or help requests for this one PC and customer, within Front Desk's limits, until the
  shop disconnects it. They could not read anything. A key nobody picks up stops working after 24 hours.
  The real version should have VitalWatch's own Windows service own this folder, as noted below.

Never in these files: recovery keys, passwords, serial numbers, the customer's name, the ticket, technician notes. (`enroll.json` holds only the key above.)
A drive tested on the bench is never sent, because VitalWatch on the bench PC is not that customer's.

## Before customers get it

- Anyone who uses the PC can change these files. Both apps show them only as plain text and check every field.
  The real version should have VitalWatch's own Windows service own the folder.
- "What we did" comes from Triage's customer report. If the report's wording is wrong, VitalWatch shows it wrong too.
