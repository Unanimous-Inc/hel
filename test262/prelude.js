// The test262 harness, in the language under test: assert, sameValue, notSameValue, throws and
// compareArray, plus the two $ doors a test262 file reaches for. Prepended to every file verbatim,
// the way the reference's own runner does it.
function Test262Error(message) {
  this.message = message;
  this.name = "Test262Error";
}
Test262Error.prototype.toString = function () {
  return "Test262Error: " + this.message;
};
function $ERROR(message) {
  throw new Test262Error(message);
}
function $DONE(error) {
  if (error !== undefined) {
    throw error;
  }
}
function assert(condition, message) {
  if (!condition) {
    throw new Test262Error(message === undefined ? "assertion failed" : message);
  }
}
function messageOf(prefix, message) {
  if (message === undefined) {
    return prefix;
  }
  return message + ": " + prefix;
}
assert.sameValue = function (actual, expected, message) {
  if (!Object.is(actual, expected)) {
    throw new Test262Error(messageOf("expected " + String(expected) + " but got " + String(actual), message));
  }
};
assert.notSameValue = function (actual, expected, message) {
  if (Object.is(actual, expected)) {
    throw new Test262Error(messageOf("expected a value other than " + String(expected), message));
  }
};
assert.throws = function (ctor, fn, message) {
  var caught = false;
  var error;
  try {
    fn();
  } catch (e) {
    caught = true;
    error = e;
  }
  if (!caught) {
    throw new Test262Error(messageOf("expected the function to throw", message));
  }
  if (ctor === undefined) {
    return error;
  }
  if (!(error instanceof ctor)) {
    throw new Test262Error(messageOf("expected " + ctor.name + " but got " + String(error), message));
  }
  return error;
};
assert.compareArray = function (actual, expected, message) {
  if (actual.length !== expected.length) {
    throw new Test262Error(messageOf("expected length " + String(expected.length) + " but got " + String(actual.length), message));
  }
  var i = 0;
  while (i < actual.length) {
    if (!Object.is(actual[i], expected[i])) {
      throw new Test262Error(messageOf("expected " + String(expected[i]) + " at index " + String(i) + " but got " + String(actual[i]), message));
    }
    i = i + 1;
  }
};
