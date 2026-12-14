package com.pantrypilot.shared.events;

import java.time.Instant;

/** A pantry change was undone. Published by the core module, consumed by the insights module. */
public record ChangeUndone(long householdId, long userId, long undoneTxnId, Instant at) {
}
