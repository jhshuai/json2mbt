// The page: it gives the fields to json2mbt, compiled from MoonBit to
// JavaScript in json2mbt.js, and shows what it writes. Nothing leaves the page.

import { generate } from "./json2mbt.js";
import { examples, request } from "./examples.js";

window.json2mbtReady = true;

const $ = (id) => document.getElementById(id);
const fields = {
  name: $("name"),
  samples: $("samples"),
  lines: $("lines"),
  reject: $("reject"),
  int64: $("int64"),
  noFormats: $("no-formats"),
  maps: $("maps"),
  tags: $("tags"),
  widen: $("widen"),
};
const tabs = [
  { button: $("tab-code"), key: "code", file: (stem) => `${stem}.mbt` },
  { button: $("tab-tests"), key: "tests", file: (stem) => `${stem}_wbtest.mbt` },
  { button: $("tab-schema"), key: "schema", file: (stem) => `${stem}.schema.json` },
];
let selected = tabs[0];
let answer = {};
let timer = 0;

function values() {
  const found = {};
  for (const [key, field] of Object.entries(fields)) {
    found[key] = field.type === "checkbox" ? field.checked : field.value;
  }
  return found;
}

function run() {
  clearTimeout(timer);
  const started = performance.now();
  try {
    answer = JSON.parse(generate(request(values())));
  } catch (error) {
    answer = { errors: [`json2mbt stopped: ${error}`] };
  }
  show(performance.now() - started);
}

function later() {
  clearTimeout(timer);
  timer = setTimeout(run, 150);
}

function show(milliseconds) {
  const errors = answer.errors || [];
  const warnings = answer.warnings || [];
  const list = $("diagnostics");
  list.replaceChildren(
    ...[...errors, ...warnings].map((text) => {
      const item = document.createElement("li");
      item.className = text.startsWith("error") ? "error" : "warning";
      item.textContent = text;
      return item;
    }),
  );
  const time = `${milliseconds.toFixed(1)} ms`;
  if (errors.length > 0) {
    const count = errors.length === 1 ? "1 error" : `${errors.length} errors`;
    $("status").textContent = `Rejected, with ${count}: json2mbt writes code only when every sample would come back unchanged. (${time})`;
    $("status").className = "rejected";
  } else {
    const types = (answer.code.match(/^pub(\(all\))? (struct|enum) /gm) || []).length;
    const notes = warnings.length === 0 ? "" : warnings.length === 1 ? ", 1 warning" : `, ${warnings.length} warnings`;
    $("status").textContent = `${types} ${types === 1 ? "type" : "types"}${notes}, in ${time}.`;
    $("status").className = "written";
  }
  showTab();
}

function showTab() {
  for (const tab of tabs) {
    const on = tab === selected;
    tab.button.setAttribute("aria-selected", String(on));
    tab.button.tabIndex = on ? 0 : -1;
  }
  $("output").setAttribute("aria-labelledby", selected.button.id);
  const text = answer[selected.key];
  $("output-text").textContent = text === undefined ? "No code: see the errors above." : text;
  const written = text !== undefined;
  $("copy").disabled = !written;
  $("download").disabled = !written;
  $("keep").disabled = answer.schema === undefined;
}

function stem() {
  const name = fields.name.value.trim() || "Root";
  return name.replace(/([a-z0-9])([A-Z])/g, "$1_$2").toLowerCase();
}

function load(example) {
  fields.name.value = example.name;
  fields.samples.value = example.samples;
  fields.lines.checked = example.lines;
  fields.reject.checked = false;
  fields.int64.checked = false;
  fields.noFormats.checked = false;
  fields.maps.value = example.maps || "";
  fields.tags.value = example.tags || "";
  fields.widen.value = "";
  $("widen-box").open = false;
  run();
}

for (const [i, example] of examples.entries()) {
  $("example").add(new Option(example.title, String(i)));
}
$("example").addEventListener("change", () => load(examples[Number($("example").value)]));
for (const field of Object.values(fields)) {
  field.addEventListener(field.type === "checkbox" ? "change" : "input", later);
}

for (const tab of tabs) {
  tab.button.addEventListener("click", () => {
    selected = tab;
    showTab();
  });
}
$("tabs").addEventListener("keydown", (event) => {
  const step = { ArrowRight: 1, ArrowLeft: -1 }[event.key];
  if (step === undefined) return;
  selected = tabs[(tabs.indexOf(selected) + step + tabs.length) % tabs.length];
  showTab();
  selected.button.focus();
  event.preventDefault();
});

$("copy").addEventListener("click", async () => {
  try {
    await navigator.clipboard.writeText(answer[selected.key]);
    $("copy").textContent = "Copied";
  } catch {
    getSelection().selectAllChildren($("output-text"));
    $("copy").textContent = "Selected; copy it";
  }
  setTimeout(() => ($("copy").textContent = "Copy"), 1500);
});

$("download").addEventListener("click", () => {
  const link = document.createElement("a");
  link.href = URL.createObjectURL(new Blob([answer[selected.key]], { type: "text/plain" }));
  link.download = selected.file(stem());
  link.click();
  URL.revokeObjectURL(link.href);
});

$("keep").addEventListener("click", () => {
  fields.widen.value = answer.schema;
  fields.samples.value = "";
  $("widen-box").open = true;
  run();
  $("status").textContent = "The schema is kept below. Paste new samples to widen the type: it will fit them and the samples the schema was made from.";
  fields.samples.focus();
});

load(examples[0]);
