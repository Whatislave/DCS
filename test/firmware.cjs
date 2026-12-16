// Execute the built HEX with AVR8js' CPU and a small ATmega8 I/O model.
// Only CTC at clk/1 and register-level USART events are modelled.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const { CPU, avrInstruction, avrInterrupt } = require('avr8js');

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
  let epoch, tick, next = Infinity, worst = 0;
  cpu.writeHooks[0x4e] = value => { // TCCR1B
    if (!value) return;
    assert.equal(value, 9);
    assert.equal(cpu.data[0x59], 0x10); // OCIE1A
    assert.equal(cpu.data[0x29], 1);    // UBRRL
    assert.equal(cpu.data[0x40], 0x86); // URSEL, 8N1
    epoch = tick = cpu.cycles + 1;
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
  return { run, tx, worst: () => worst };
}

const fast = board('minimum');
fast.run(400000);
assert(fast.tx.length > 1200);
const bytes = Buffer.from('ping\r\npong\r\n');
for (const [i, {time, byte}] of fast.tx.entries()) {
  assert.equal(byte, bytes[i % bytes.length]);
  assert.equal(time, 3840 + 27 + i * 320);
}
console.log('minimum:', fast.tx.length, 'bytes at 320 cycles/byte, max ISR', fast.worst());
