# Interaction lessons

- Check the accessibility tree both before and after selecting a custom folder. A visible filename must not merge the adjacent Choose and Stop Scanning actions into a single inaccessible row.
- A cleanup receipt is history, not the current inventory. After a mutation, verify the list the user returns to, including partial success and cancellation of a follow-up confirmation; it must not require a manual rescan.

- A selection needs a visible next action beside its count and size. Do not make
  an icon-only window toolbar the only path from a checked row to cleanup.
- Menu titles must distinguish the clicked row from a checked group. Test the
  counterexample: right-click an unchecked row while other rows remain checked.
- Check the final irreversible confirmation and its Cancel path in the real
  interface with fake operations; a successful staging step is not deletion.
- Keep the existing Dock icon after the user prefers it. Small-size legibility
  alone is not a reason to replace familiar artwork; show future variants
  separately before changing the bundled icon.
- For a low-space alert, distinguish moving files to Trash from freeing disk space. Offer verified permanent deletion in the same review flow, without treating the notification click or a move as permission to delete.
- Verify the ordinary Quick Cleanup entry point as well as notification shortcuts. A review listing many items must let the user exclude individual rows, and the operation must use the remaining checked identities.
