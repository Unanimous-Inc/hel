function counter(start) {
  let n = start;
  return function step(by) {
    n = n + by;
    return n;
  };
}
const next = counter(10);
next(1);
next(2);
const words = ["gamma", "alpha", "beta"];
words.sort();
return { value: next(3), words: words, upper: words.map(w => w.toUpperCase()) };
