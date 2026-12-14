package com.innocence.server.common.sync;

/** Invalidation only. Readers still fetch authoritative, authenticated REST data. */
public record HomeChange(Long owner, Kind kind) {
    public enum Kind { PLAN, FOCUS }

    public static HomeChange plan(Long owner) { return new HomeChange(owner, Kind.PLAN); }
    public static HomeChange focus(Long owner) { return new HomeChange(owner, Kind.FOCUS); }
}
