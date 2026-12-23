// What a program is here: source in, one value out, nothing else touched.
const xs = [1, 2, 3, 4, 5];
const squares = xs.map(n => n * n).filter(n => n % 2 === 1);
console.log("odd squares:", squares.join(","));
return { squares: squares, total: squares.reduce((a, b) => a + b, 0), json: JSON.stringify(squares) };
