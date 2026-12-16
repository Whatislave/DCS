// Execute the built HEX with AVR8js' CPU and a small ATmega8 I/O model.
// Only CTC at clk/1 and register-level USART events are modelled.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const { CPU, avrInstruction, avrInterrupt } = fs.existsSync('.pio/testdeps/avr8js')
  ? require('../.pio/testdeps/avr8js') : require('avr8js');

function loadHex(env) {
  const flash = new Uint8Array(8192);
  const hex = fs.readFileSync('.pio/build/' + env + '/firmware.hex', 'ascii');
  for (const line of hex.trim().split(/\r?\n/)) {
    const row = Buffer.from(line.slice(1), 'hex');
    assert.equal(row.reduce((a, b) => a + b, 0) & 255, 0);
    if (row[3] === 0) flash.set(row.subarray(4, -1), row.readUInt16BE(1));
    else assert.equal(row[3], 1);
  }
  return new Uint16Array(flash.buffer);
}

function board(env) {
  const cpu = new CPU(loadHex(env), 1024);
  const tx = [];
  const rx = [];
  cpu.readHooks[0x2b] = () => 0x20 | (rx.length ? 0x80 | rx[0].status : 0);
  cpu.readHooks[0x2c] = () => rx.shift().byte;
  let epoch, tick, next = Infinity, worst = 0;
  cpu.writeHooks[0x4e] = value => { // TCCR1B
    if (!value) return;
    assert.equal(value, 9);
    assert.equal(cpu.data[0x59], 0x10); // OCIE1A
    assert.equal(cpu.data[0x29], 1);    // UBRRL
    assert.equal(cpu.data[0x40], 0x86); // URSEL, 8N1
    epoch = cpu.cycles + 1;
    tick = epoch - cpu.dataView.getUint16(0x4c, true);
    next = tick + 1 + cpu.dataView.getUint16(0x4a, true);
  };
  cpu.writeHooks[0x4a] = low => {
    if (epoch === undefined) return;
    const step = (cpu.data[0x4b] << 8) + low + 1;
    assert(step >= 320 && step < 640 && !(step % 4));
    next = tick + step;
    assert(cpu.cycles + 1 < next);
  };
  cpu.readHooks[0x4c] = () => cpu.cycles - tick;
  cpu.writeHooks[0x2c] = byte => {
    const time = cpu.cycles - epoch;
    if (tx.length) assert(time - tx.at(-1).time >= 320);
    tx.push({ time, byte });
    return true;
  };

  function run(cycles) {
    const until = cpu.cycles + cycles;
    while (cpu.cycles < until) {
      if (cpu.cycles >= next) {
        assert(cpu.interruptsEnabled);
        tick = next;
        next += cpu.dataView.getUint16(0x4a, true) + 1;
        avrInterrupt(cpu, 6);
        cpu.cycles += 2; // avrInterrupt charges 2 of the 4 entry cycles
      }
      const reti = cpu.progMem[cpu.pc] === 0x9518;
      avrInstruction(cpu);
      if (reti) worst = Math.max(worst, cpu.cycles - tick);
    }
    assert(worst < 320);
  }
  function send(text, damaged = -1) {
    for (const [i, byte] of Buffer.from(text).entries()) {
      run(320);
      assert(rx.length < 2);
      rx.push({byte, status: i === damaged ? 0x10 : 0});
    }
  }
  const output = () => Buffer.from(tx.map(t => t.byte)).toString();
  return { run, send, tx, output, worst: () => worst };
}

const fast = board('minimum');
fast.run(400000);
assert(fast.tx.length > 1200);
const bytes = Buffer.from('ping\r\npong\r\n');
for (const [i, {time, byte}] of fast.tx.entries()) {
  assert.equal(byte, bytes[i % bytes.length]);
  assert.equal(time, 3840 + i * 320);
}
console.log('minimum:', fast.tx.length, 'bytes at 320 cycles/byte, max ISR', fast.worst());

const demo = board('ATmega8');
demo.run(16010000);
assert.equal(demo.output(), 'ping\r\nping\r\npong\r\n');
assert.deepEqual([0, 6, 12].map(i => demo.tx[i].time), [8000000, 16000000, 16001920]);

function command(b, line, expected = '+', damaged = -1) {
  const before = b.tx.length;
  b.send(line + '\n', damaged);
  b.run(30000);
  const output = b.output().slice(before);
  const replies = [...output.matchAll(/[+!]\r\n/g)];
  assert.deepEqual(replies.map(m => m[0][0]), [expected], line + ' -> ' + JSON.stringify(output));
  return before + replies[0].index;
}

const b = board('ATmega8');
b.run(5000);
command(b, 'T1 4000000');
command(b, 'T2 8000000\r');
command(b, 'R');
command(b, 'T 3840 3840', '!');
command(b, 'T 3840 7680');
command(b, 'T 4800 4800');
command(b, 'T2 4804', '!');
command(b, 'T 4796 4796', '!');
command(b, 'S1 longer', '!');
command(b, 'S2 test');
command(b, 'S1 abc');
command(b, 'S2 A B');
const ack = command(b, 'T 4804 4804');
const anchor = b.tx[ack].time - 320;
for (const invalid of ['T1 0', 'T1 -4', 'T1 2147483648', 'T2 4294972100',
    'T 2147483640 2147483644', 'T 4805 4805', 'T 4804 4808', 'S1 ',
    'S1 ' + 'x'.repeat(33), 'R!', 'T1 4804x',
    'T1 4804 ', 'R\rR', '', 'unknown']) {
  command(b, invalid, '!');
}
command(b, 'S1 BAD', '!', 4); // framing error
const stream = b.output();
const lines = [...stream.slice(ack).matchAll(/(abc|A B|!|\+)\r\n/g)];
let next = 1;
let second = false;
let pos = ack;
for (const match of lines) {
  assert.equal(ack + match.index, pos);
  for (let i = 1; i < match[0].length; i++) {
    assert.equal(b.tx[pos+i].time - b.tx[pos].time, i * 320);
  }
  if (match[1].length > 1) {
    assert.equal(match[1], second ? 'A B' : 'abc');
    assert.equal(b.tx[pos].time, anchor + next * 4804 + (second ? 1600 : 0));
    if (second) next++;
    second = !second;
  }
  pos += match[0].length;
}
assert(next > 90);
assert(stream.length - pos < 5);
console.log('commands:', next - 1, 'intact periods during rejected changes, max ISR', b.worst());

// Exact minimum including command replies. Repeated changes arrive while
// the UART is busy. No accepted change may cut a line in two.
const busy = board('ATmega8');
busy.run(5000);
const start = command(busy, 'T 4800 4800');
command(busy, 'S1 abcde', '!');
command(busy, 'T 4800 4804', '!');
command(busy, 'T 4800 4800');
command(busy, 'R');
command(busy, 'S1 PING');
command(busy, 'S2 PONG');
busy.run(50000);
const result = busy.output().slice(start).split('\r\n');
for (const line of result.slice(0, -1)) {
  assert(['+', '!', 'ping', 'pong', 'PING', 'PONG'].includes(line), line);
}
assert(busy.output().includes('PING\r\nPONG\r\n'));

// 32-byte payloads and unequal periods that are not whole frames.
const long = board('ATmega8');
long.run(5000);
const aText = 'a'.repeat(32), bText = 'b'.repeat(32);
command(long, 'S1 ' + aText);
command(long, 'S2 ' + bText);
command(long, 'T 22716 22716', '!');
command(long, 'T 22720 22720');
const pair = command(long, 'T 43528 65292');
long.run(1800000);
const base = long.tx[pair].time - 320;
const expected = [];
for (const [period, phase, text] of [[43528, 0, aText], [65292, 10880, bText]]) {
  for (let t = base + period + phase; t <= long.tx.at(-1).time; t += period) {
    for (const [i, byte] of Buffer.from(text + '\r\n').entries()) {
      if (t + 320*i <= long.tx.at(-1).time) expected.push({time: t + 320*i, byte});
    }
  }
}
assert.deepEqual(long.tx.slice(pair+3), expected.sort((a, b) => a.time - b.time));

// Compare the firmware's binary GCD to a separate Euclidean implementation.
const limits = board('ATmega8');
limits.run(5000);
function accepts(x, y) {
  let a = x, b = y;
  while (b) [a, b] = [b, a % b];
  return a >= (x === y ? 4800 : 3840);
}
const pairs = [[2147483644, 2147483644], [2147483644, 4], [4, 2147483644],
  [134217728, 1073741824], [2147483640, 2147483644], [3840, 7680], [7680, 3840]];
for (let i = 0; i < 80; i++) {
  const step = 3840 + i * 4;
  pairs.push([step, 2 * step], [step * 99991, step * 131071], [step * 99991, step * 131071 + 4]);
}
for (const [x, y] of pairs) command(limits, 'T ' + x + ' ' + y, accepts(x, y) ? '+' : '!');
console.log('boundaries:', pairs.length, 'period pairs,', expected.length, 'long-message bytes, max ISR',
  Math.max(limits.worst(), long.worst(), busy.worst()));
