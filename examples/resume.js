// A program that has to wait for an answer it can only get from the host. The run stops at `ask`,
// leaves the process as bytes, and the answer given to `hel resume` is that call's result.
const greeting = echo("hello");
const answer = ask(1);
return [greeting, answer, answer * 2];
