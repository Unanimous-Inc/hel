// The only way out of the run is a function the embedder handed in.
const greeting = echo("hello");
const doubled = double(21);
let refusal = "none";
try {
  boom("the tool said no");
} catch (e) {
  refusal = e.kind + ": " + e.message;
}
return { greeting: greeting, doubled: doubled, refusal: refusal };
