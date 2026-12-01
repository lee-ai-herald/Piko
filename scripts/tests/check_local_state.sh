#!/bin/sh
set -eu
cd "$(dirname "$0")/../.."
tmp_dir=$(mktemp -d)
trap 'rm -rf "$tmp_dir"' EXIT
xcrun swiftc -o "$tmp_dir/local-state" \
    reminders-menubar/Constants.swift \
    reminders-menubar/Models/PinnedPanelLevel.swift \
    reminders-menubar/Models/QuickNoteItem.swift \
    reminders-menubar/Services/QuickNotesStore.swift \
    reminders-menubar/Views/NotesView/NoteMarkdownView.swift \
    scripts/tests/local_state.swift
TZ=America/New_York "$tmp_dir/local-state"
