// Every door a JavaScript program usually has, tried on purpose. Each one is absent: the runtime
// gives a program no file, no network, no process and no clock, so the failures below are the
// capability being missing rather than a policy refusing it.
const report = [];
const attempts = [
  function () { return fetch("https://example.com"); },
  function () { return require("fs"); },
  function () { return process.exit(1); },
  function () { return new Date(); }
];
for (const attempt of attempts) {
  try {
    attempt();
    report.push("reached");
  } catch (e) {
    report.push(e.name + ": " + e.message);
  }
}
return report;
