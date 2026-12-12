// The examples of the playground, written for it. tools/playground.py check
// runs each through json2mbt.

export const examples = [
  {
    title: "Users of an API",
    name: "User",
    lines: true,
    samples: `{"id": 1, "login": "ada", "email": "ada@example.com", "plan": {"name": "free", "seats": 1}, "created_at": "2024-05-01T12:30:00Z"}
{"id": 3000000000, "login": "grace", "email": null, "created_at": "2025-01-31T08:00:00+08:00", "tags": ["admin"]}
`,
  },
  {
    title: "Events told apart by a key",
    name: "Event",
    lines: true,
    tags: "/type",
    samples: `{"type": "push", "id": "e1", "repo": "moon/core", "commits": 3}
{"type": "watch", "id": "e2", "repo": "moon/core"}
{"type": "issue", "id": "e3", "repo": "moon/x", "issue": {"number": 12, "title": "Crash on empty input", "labels": ["bug"]}}
`,
  },
  {
    title: "Prices keyed by currency",
    name: "Product",
    lines: true,
    maps: "/prices",
    samples: `{"sku": "tea-01", "prices": {"usd": 3.5, "eur": 3.25}, "stock": {"2024-05-01": 12, "2024-05-02": 9}}
{"sku": "mug-02", "prices": {"usd": 12, "jpy": 1800}, "stock": {}}
`,
  },
  {
    title: "Several kinds of values in one place",
    name: "Reading",
    lines: true,
    samples: `{"id": 7, "value": 1.5, "unit": "kg", "range": [0, 10]}
{"id": 8, "value": "n/a", "unit": null, "range": null}
{"id": 9, "value": [1, 2], "note": {"by": "lab"}}
`,
  },
  {
    title: "Numbers that a Double cannot hold",
    name: "Account",
    lines: false,
    samples: `{
  "number": 98765432109876543210,
  "balance": 0.30000000000000004,
  "rate": 0.1000000000000000055511151231257827
}
`,
  },
  {
    title: "One document",
    name: "Package",
    lines: false,
    maps: "/deps",
    samples: `{
  "name": "json2mbt",
  "version": "0.1.0",
  "deps": {"moonbitlang/x": "0.5.10"},
  "targets": ["wasm", "wasm-gc", "js", "native"],
  "release": {"date": "2026-12-12", "id": "123e4567-e89b-12d3-a456-426614174000"}
}
`,
  },
];

// The request of json2mbt for the fields of the page.
export function request(fields) {
  const pointers = (text) => (text || "").split(/\s+/).filter(Boolean);
  return JSON.stringify({
    name: fields.name || "",
    samples: fields.samples || "",
    lines: Boolean(fields.lines),
    rejectUnknownKeys: Boolean(fields.reject),
    int64: Boolean(fields.int64),
    formats: !fields.noFormats,
    maps: pointers(fields.maps),
    tags: pointers(fields.tags),
    widen: fields.widen || "",
  });
}
