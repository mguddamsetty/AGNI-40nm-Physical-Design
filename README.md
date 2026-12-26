# AGNI | 40 nm microprocessor physical design

**Mahatru Guddamsetty** · RV Skills Design Centre · RTL to GDSII

I implemented a microprocessor block in a simulated industrial ASIC design environment. I used Synopsys IC Compiler II for physical implementation, PrimeTime for setup and hold analysis, and Siemens Calibre for physical verification. My main challenge was closing timing around the memory banks while keeping the power grid and routing channels within budget.

[40 nm results](#40-nm-project-results) · [Design](#processor-and-memory-system) · [Layout views](#layout-views) · [Verification](#functional-verification) · [Run locally](#run-locally) · [File guide](#file-guide)

![AGNI physical design flow from RTL and power intent to release](docs/flow.svg)

## 40 nm project results

The figures below come from my 40 nm project summary. The separate [open implementation](#open-implementation) provides source code, simulations, a mapped netlist and placement data that can be inspected without the training lab's libraries.

| What I measured | Project result | What changed |
|---|---:|---|
| Worst setup slack | **−0.35 ns → +0.05 ns** | I resized critical cells, changed threshold voltages, optimized buffers and restructured paths through ECOs. The net gain was 400 ps. |
| MCMM closure | **First pass at signoff** | I iterated during implementation and checked setup and hold across the active modes and corners. |
| Clock skew | **18% lower** | I used multi-source CTS with an H-tree distribution strategy. |
| Maximum IR drop | **7.2% → below 4.8%** | I refined the power distribution network. The final value cleared the 5% target. |
| Routing congestion | **22% lower** | I reoriented macros, reserved tracks and applied non-default routing rules. |
| Leakage power | **About 18% lower** | I combined power gating with multi-Vt optimization. |
| Dynamic power | **About 12% lower** | I used UPF power intent and dynamic voltage and frequency scaling. |
| Electromigration | **91% fewer violations** | I checked rail reliability as part of power integrity closure. |
| Physical verification | **100+ DRC and 20+ LVS violations resolved** | I corrected layout and connectivity issues, repaired antenna violations and reached clean DRC and LVS. |
| Flow runtime | **30% shorter** | I automated placement tasks, timing report extraction and ECO iterations with Tcl and Python. |

The 40 nm handoff included tape-out-ready GDSII after timing, manufacturability and IR/EM review. The original commercial tool databases and signoff reports are unavailable. An earlier project summary lists 6.1% lower leakage and 8.4% lower dynamic power. The table uses the figures from the detailed project description. The two summaries do not specify a common baseline.

### AGNI design targets

The RV training material describes AGNI as an LC3-based system with image processing and AES. The design brief specifies a 40 nm process, roughly 0.4 million gates, a 4.52 mm² L-shaped outline, seven metal layers, four clock domains and nine power domains. The target clock frequency is 1 GHz. The power plan uses 1.18 V and 1.10 V rails, LVT, SVT and HVT cells, a 450 mW budget and a combined VDD/VSS drop limit of 5%. These are design targets. Gate equivalents and standard-cell instance counts use different units.

## Open implementation

This repository contains an independently written implementation of the AGNI architecture. The concrete register map, firmware, SRAM organization and placement coordinates belong to this version. The runnable flow uses **Nangate45** and a 256 × 16 SRAM model. The [40 nm tool scripts](flow/40nm/) use a separate site configuration so the licensed libraries remain outside this repository.

![KLayout placement of the processor, logic regions and 34 memory macros](docs/screenshots/placement.png)

*KLayout · Nangate45 placement.* The four top memories serve AES. The three below them serve word transformation and memory test. The two lower arrays hold the DMA scratchpad on the left and image storage on the right. Logic occupies the intervening rows.

| Result from this checkout | Value | Evidence |
|---|---:|---|
| Placed instances | 12,197, including 12,163 standard cells and 34 SRAMs | [Placement report](reports/placement.json) |
| Clock endpoints | 1,458 flip-flops and 34 SRAMs | [Clock report](reports/clocks.json) |
| Logical connectivity | 14,212 nets, 48,738 instance pins, 114 top-level port bits | [SQLite database](database/agni.sqlite) |
| Cell and SRAM area | 125,786.346 µm² | [Yosys area report](reports/mapped_area.rpt) |
| Placement boundary area | 213,002.16 µm² | [DEF](physical/agni.def) |
| Estimated signal wirelength | 761,805.045 → 677,906.315 µm, **11.01% lower** | [Eight placement passes](reports/placement.json) |
| Placement checks | 0 overlaps, 0 off-grid cells, 0 instances outside the boundary | [Placement code](scripts/place.py) |
| RTL vs. mapped simulation | 21 signals, 4,546 timestamps, **0 mismatches** | [Pin comparison](reports/pin_comparison.json) |

The open build ends at **pre-route placement**. It includes planning views for power, clocks and routing demand. The GDSII streams contain standard-cell layout and SRAM abstracts. Fabrication requires a qualified technology kit, complete macro layouts, routed interconnect, extraction and fresh signoff. The screenshots below come from KLayout. The waveform figures come from Icarus Verilog traces.

## Processor and memory system

[`agni`](rtl/agni.v) integrates a 16-bit, word-addressed [LC3 core](rtl/lc3.v) with eight registers, condition codes, separate instruction and data interfaces and six memory-mapped peripherals. The PC resets to `x3000`. A rising edge with request and acknowledge high transfers one word. The controller holds outstanding requests across stalls. Disabling `runEnable` prevents the next fetch and allows the current operation to drain.

The core supports arithmetic, Boolean operations, branches, subroutines, address generation, direct and indirect memory access and traps. `TRAP x25` halts. Other traps read the vector table. This user-mode core stops on privileged RTI and the reserved opcode. External memory supplies instructions and data outside the peripheral pages.

| Instance | Clock | Word addresses | SRAM banks | Function |
|---|---|---|---:|---|
| [uCipher](rtl/aes_pair.v) | cipherClk | xF000–xF0FF | 4 | AES-128 encryption, decryption and result recall |
| [uImage](rtl/megatron.v) | imageClk | xF100–xF1FF | 11 | Sample processing and a 256-bin histogram |
| [uDma](rtl/dmac_mem_toplevel.v) | sysClk | xF200–xF2FF | 16 | Overlap-safe scratchpad transfers |
| [uTransform](rtl/mem_data_trans_toplevel.v) | sysClk | xF300–xF3FF | 2 | Byte swap, XOR, pass-through and bit reversal |
| [uUart](rtl/cont_uart_toplevel.v) | ioClk | xF400–xF4FF | 0 | Programmable 8N1 serial interface |
| [uBist](rtl/mbist_prog.v) | sysClk | xF500–xF5FF | 1 | Destructive memory test with first-failure capture |

The 34 single-port banks total 8,704 words, or 17 KiB. [`sram256x16`](rtl/sram256x16.v) uses a synchronous behavioral memory in RTL simulation and binds a macro in synthesis. Each [clock crossing](rtl/mmio_cdc.v) permits one pending operation. Toggle synchronizers carry request and completion. The command and response buses stay stable while the other side captures them.

### Timing and power intent

[`agni.sdc`](constraints/agni.sdc) defines clock periods, I/O delays, loads, transition times and setup and hold uncertainty. The default periods are 1 ns for `sysClk`, 2 ns for `cipherClk`, 4 ns for `imageClk` and 8 ns for `ioClk`. The secondary periods and interface budgets are integration choices. The constraints cut first-stage synchronizer paths and bound the bundled data transfers. Check register names after elaboration and constrain reset at every destination clock.

[`agni.upf`](power/agni.upf) divides the design into the top domain, four switchable logic domains, three memory domains and the MBIST domain. The LC3 uses 1.10 V. The other domains use 1.18 V. The power-state table enumerates 16 steady-state switch combinations. The four bits of `isolate` control the CPU, cipher, image and DMA/transform groups in that order, beginning at bit 0.

The external power controller must drain transactions before asserting isolation and removing power. On wake it must restore the rail, provide clocks, apply synchronous reset and then release isolation. Global reset also affects active engines. The open RTL exercises clamps. Power-aware implementation requires the site switch, isolation, level-shifter and SRAM power-pin mappings. The example scenario set covers one functional mode. Extra DVFS points require characterized timing and voltage data.

## Layout views

### Standard-cell placement

![KLayout close-up of standard-cell geometry in the cipher region](docs/screenshots/detail.png)

*KLayout · Cipher datapath, 26 × 12 µm window.* The placement script uses a 0.19 × 1.40 µm site and flips alternate standard-cell rows. It groups cells by subsystem, then tests swaps between equal-size cells in the same window. It accepted 3,178 swaps that reduced total signal half-perimeter wirelength (HPWL). The estimate uses instance centers and excludes clock nets, constant ties and off-block pad geometry.

### Power distribution

![KLayout power mesh across the L-shaped placement](docs/screenshots/mesh.png)

*KLayout · Upper-metal planning.* Gold marks VDD and teal marks VSS. Each rail uses 29 vertical M6 stripes and 16 horizontal M7 stripes on a 22.4 µm pitch. The [mesh check](reports/mesh.json) finds 440 possible via sites per rail and a connected stripe graph. This single-supply planning view leaves pad sources, local connections, switch and via insertion, current loading and IR/EM analysis to the technology flow.

### Clock distribution

![KLayout clock guides and sink counts for the four clock domains](docs/screenshots/clocks.png)

*KLayout · Clock distribution to 1,492 endpoints.* The diamonds mark virtual root locations. The [clock planner](scripts/clock_plan.py) splits sink groups along their longest dimension and separates SRAM and register branches. The guide geometry shows where the clock networks need to reach. Skew and insertion delay require buffer selection and extracted parasitics.

### Routing demand

![KLayout estimated signal demand across placement bins](docs/screenshots/demand.png)

*KLayout · Estimated wirelength per 7 × 7 µm bin.* The red region covers the central AES logic and parts of the CPU and DMA logic. The estimator spreads each signal's HPWL across its bounding box. Colors show ten demand bands from low in navy to high in red. [Band limits](physical/agni_demand.csv) use µm of estimated wire per bin. Router capacity and overflow require global routing.

## Functional verification

The [RTL log](reports/rtl.log) contains five self-checking benches. Four also run against the [mapped netlist](netlist/agni_mapped.v) and [functional cell models](pdk/logic_cells.v). The [gate log](reports/gate.log) records those results. These are zero-delay checks.

| Test | Checks |
|---|---|
| [tb_lc3](verification/tb_lc3.sv) | Seven cases covering arithmetic, branches, calls, traps, indirect access, stalls and reset during a store |
| [tb_peripherals](verification/tb_peripherals.sv) | 3,169 checks across DMA, transform, image, UART and MBIST. This RTL bench injects a faulty SRAM read to verify the diagnostics. |
| [tb_aes](verification/tb_aes.sv) | Known-answer vectors, both directions, boundary slots, recall and reset during operation |
| [tb_aes_system](verification/tb_aes_system.sv) | CPU-driven encryption and decryption with independent clocks and external memory stalls |
| [tb_agni](verification/tb_agni.sv) | Two firmware runs, all six peripheral pages, independent clocks, selective isolation, UART loopback and 18 checked MMIO result words |

![LC3 bus timing with a store, load and incremented store](docs/screenshots/bus.svg)

*Icarus Verilog · LC3 external bus.* The sum program writes 55 (`x0037`), reads it back and writes 56 (`x0038`). It completes 37 fetches in 102 processor cycles with 16 instruction stalls and six data stalls.

![UART frame and external memory readback](docs/screenshots/uart.svg)

*Icarus Verilog · UART loopback.* The integration program transmits `xA6` and stores the received byte at `x400D`. The complete MMIO test executes 165 fetches in 958 processor cycles. The testbench uses 10, 14, 22 and 26 ns periods to exercise independent clock edges.

[RTL trace](reports/agni.vcd) · [Mapped trace](reports/agni_gate.vcd) · [Comparison code](scripts/compare_pins.py)

The comparison uses the last value at each recorded timestamp from the first reset release at 70 ns through 10,780 ns. It covers the exercised stimulus. Formal equivalence, SDF timing simulation, power-aware simulation, full-chip scan and ATPG remain separate checks.

## Run locally

From the repository root, use `python run.py check` to verify the supplied database, netlist hashes and pin traces. This check uses Python's standard library. For a full build, install Icarus Verilog with `iverilog` and `vvp` on the PATH. The tested environment used Python 3.14, Icarus Verilog 13, Yosys 0.60 through YoWASP and KLayout 0.30.14.

```sh
python -m pip install -r requirements.txt
python scripts/setup_platform.py --fetch
python run.py all
```

The Nangate45 platform is an external dependency for synthesis and placement. The [setup script](scripts/setup_platform.py) checks 11 files against the [pinned manifest](pdk/nangate45/manifest.json). For an offline install, use `python scripts/setup_platform.py --from-dir /path/to/flow/platforms/nangate45` with a matching local OpenROAD checkout. Run `python scripts/setup_platform.py --check` to verify an existing installation. The saved results and both simulation suites work without downloading these files.

The build replaces the generated artifacts in this checkout. The Python driver uses native `yosys` if available and otherwise invokes the pinned YoWASP package. Run `make all` on systems with Make and `python3`. Individual commands are useful when reviewing or changing one stage.

| Command | Effect |
|---|---|
| `python run.py rtl` | Assemble and compare the three firmware images, then run five benches and save the RTL trace. |
| `python run.py synth` | Generate functional cell models from Liberty, map logic with Yosys and ABC, check structure and assert the SRAM count. |
| `python run.py gate` | Run the four gate benches and compare top-level pins against the RTL trace. Run `rtl` first if the stimulus changed. |
| `python run.py physical` | Read the supplied flat JSON, place cells, refine HPWL and regenerate SQLite, DEF, GDSII, planning reports and KLayout screenshots. |
| `python run.py waves` | Export the two waveform SVGs from the RTL VCD. |
| `python run.py check` | Check the integrity of the saved results without running synthesis or placement. |

To edit firmware, update the `.asm` source and run `python verification/lc3_assemble.py --write`. The assembler emits one 16-bit word per line with no object header. The processor starts at `x3000`. Program lengths and expected results live in the benches.

### Inspect the physical database

Open [agni_placed.gds](physical/agni_placed.gds) with [placement.lyp](physical/placement.lyp) in KLayout. Select the `agni` top cell and display all hierarchy levels. Use [detail.lyp](physical/detail.lyp) for the transistor-level cell geometry. Layer 99 marks the boundary. Layers 101–104 carry the SRAM obstructions and 113–114 carry its LEF port geometry.

| Review stream | KLayout layer settings | Added layers |
|---|---|---|
| [Power mesh](physical/agni_mesh.gds) | [mesh.lyp](physical/mesh.lyp) | 230–235 |
| [Clock guides](physical/agni_clocks.gds) | [clocks.lyp](physical/clocks.lyp) | 220–223 and 225 |
| [Demand bins](physical/agni_demand.gds) | [demand.lyp](physical/demand.lyp) | 200–209 |

The [SQLite database](database/agni.sqlite) joins each flattened instance name and master with its coordinates, orientation and signal pins. Coordinates use nanometres. The DEF uses 2,000 database units per µm. Component `I123` corresponds to `instances.id = 123`. The DEF includes connectivity and 1,236 row segments. Top-level pins remain unplaced. Supply nets represent constants before tie-cell insertion. The [OpenROAD import script](flow/load_def.tcl) can create `build/agni.odb` with `openroad -exit flow/load_def.tcl`. This optional import needs validation with OpenROAD. KLayout verified the included DEF against the three LEF files.

Open `database/agni.sqlite` in a SQLite client to check the area breakdown and identify high-fanout nets.

```sql
SELECT block, cells, srams, area_um2
FROM block_summary
ORDER BY area_um2 DESC;

SELECT name, pin_count, round(hpwl_nm / 1000.0, 2) AS hpwl_um
FROM nets
WHERE in_estimate = 1
ORDER BY pin_count DESC, name
LIMIT 10;
```

### 40 nm implementation and signoff

The [site configuration](flow/40nm/site.example.tcl) lists the technology inputs and stage hooks. Copy it into a private directory and bind the 40 nm SRAM wrapper, timing databases, NDM references, routing technology, layer maps, TLU+ tables, GDS macros, power cells and qualified verification decks. Keep the private files outside the repository.

The ICC2 script proposes a 2,400 × 2,000 µm outline with a 700 × 400 µm corner removed to meet 4.52 mm². The site macro map supplies origins and orientations for all 34 macros. The clock hook selects legal buffers, non-default rules and trunk definitions. The power hook connects the site power pins and builds the power network. The first scenario pair enables slow-corner setup and fast-corner hold. Review additional modes, temperature, variation, exceptions and library bindings before using these scripts at a particular site.

```sh
export AGNI_SITE=/private/agni/site.tcl
export AGNI_RUN=/private/agni/runs/r001
tclsh flow/40nm/preflight.tcl
dc_shell -f flow/40nm/dc.tcl
icc2_shell -f flow/40nm/icc2.tcl
AGNI_SCENARIO=func_ss pt_shell -f flow/40nm/pt.tcl
AGNI_SCENARIO=func_ff pt_shell -f flow/40nm/pt.tcl
python3 scripts/sta_summary.py "$AGNI_RUN/pt" -o "$AGNI_RUN/timing.csv"
```

The [timing parser](scripts/sta_summary.py) reports the worst endpoint and slack per scenario and check. It counts each reported endpoint once when summing negative slack. The Tcl scripts print up to 50 paths per check, so the sum covers only the printed endpoints. Review coverage and parasitic annotation with the signoff tool.

For a reviewed ECO, supply `ecoFile` and use a fresh run directory. The implementation script legalizes incremental changes and reroutes. Extract again before checking timing, IR/EM and physical verification. Configure the three environment variables below with standalone SVRF wrappers that read `AGNI_LAYOUT`, `AGNI_TOP` and, for LVS, `AGNI_CDL`.

```sh
export AGNI_DRC_DECK=/private/agni/decks/drc.svrf
export AGNI_LVS_DECK=/private/agni/decks/lvs.svrf
export AGNI_DFM_DECK=/private/agni/decks/dfm.svrf
python3 flow/40nm/calibre.py drc lvs dfm
```

The supplied commercial scripts received Tcl and Python checks. Running them needs the licensed software, characterized process data and site-specific hooks. Inspect actual violation counts and coverage before releasing a stream. The rail hook handles EM and IR analysis separately from the Calibre wrappers.

## Register reference

### AES-128 peripheral

The LC3 accesses `uCipher` through a one-request CDC bridge. Encryption and decryption share one AES-128 engine. A single lookup port handles state bytes and round-key expansion. The engine processes one column per cycle during MixColumns. It generates round keys on demand and prepares the final round key before decryption.

Four independent single-port SRAMs hold the two input and two output banks. Each bank stores 32 slots of eight 16-bit words. The first word holds bits 127 through 112. Software selects the same slot in all four banks.

| Word address | Access | Purpose |
| --- | --- | --- |
| `xF000` | W | Command 1 encrypts, 3 decrypts, 5 recalls an encryption result and 7 recalls a decryption result. |
| `xF000` | R | Bit 0 reports busy, bit 1 reports done and bit 2 identifies the decryption bank. |
| `xF001` | R/W | Bits 4 through 0 select a slot. Writing this register clears done. |
| `xF008-xF00F` | W | Key shared by both directions and all slots |
| `xF010-xF017` | W | Plaintext source for encryption |
| `xF018-xF01F` | W | Ciphertext source for decryption |
| `xF020-xF027` | R | Eight output words after done. Reads return zero while done is clear. |

Write the full key and source block, issue a command and poll done. The peripheral ignores writes while busy. Encryption takes 278 cipher clock cycles, decryption 328 and recall 9 from command acceptance to done. These counts exclude host bus and clock crossing delays. Each compute operation stores its result and reads it back through the output SRAM before asserting done. Recall only slots written by a completed operation. Synchronous reset cancels work and clears control and key registers. It leaves SRAM contents intact.

`verification/tb_aes.sv` uses the independent known answers in [FIPS 197 (2001), Appendices B and C.1](https://csrc.nist.gov/files/pubs/fips/197/final/docs/fips-197.pdf) for both directions. It also checks slot 0, slot 31, output recall, busy-write rejection, cycle counts and reset during an active command. The substitution constants follow [FIPS 197 Update 1, Tables 4 and 6](https://doi.org/10.6028/NIST.FIPS.197-upd1).

This block implements the 128-bit primitive only. Authenticated modes, key provisioning, memory erasure and physical side-channel countermeasures fall outside its scope.

`verification/tb_aes_system.sv` boots the LC3 at `x3000` and runs the same 28-word ROM image twice with independent input blocks. The program writes MMIO through the clock crossing, polls done, copies the result to external addresses `x4010-x4017` and halts. The bench injects instruction and data bus stalls. It samples only top-level signals, so the same checks apply to RTL and the mapped netlist. With a 10 ns processor period and 14 ns cipher period, the encryption run takes 978 processor cycles and 29 status polls. The decryption run takes 1,045 cycles and 34 polls. These are functional simulation settings, independent of the physical design clock targets.

### Image, DMA, transform, UART and MBIST

Use 16-bit word addresses. Add the offset below to the peripheral base. On the image, DMA, transform and memory-test pages, write 1 to offset 0 to start. Read offset 0 for busy (bit 0), done (bit 1), invalid range (bit 2) and MBIST mismatch (bit 3). Writes during an operation have no effect. Start clears previous results. An invalid command sets bit 2 without starting. Write 0 to idle control to clear status.

Each SRAM holds 256 words of 16 bits. Before reading a memory window, write its index register to issue a synchronous read, even after a write or completed command. Then read the corresponding data register. Initialize source data before use. Reset clears controllers and leaves SRAM contents untouched.

| Base | Engine | Word offsets and operating limits |
|---|---|---|
| `xF100` | Megatron | 1 selects pixel 0-1279. Writes to 2 push an 8-bit sample, advance and wrap. Read 2 for raw data and 3 for the result. Set length 1-1280 at 4. Write bin 0-255 to 5 and read its count at 6. Mode 7 selects pass, negative, threshold or half intensity (0-3). Offset 8 sets the inclusive lower threshold for a white pixel. |
| `xF200` | DMA | 1 and 2 select source and destination, 3 sets length, 4 reports words left, 5 selects a 12-bit index and 6 reads or writes its data. Transfers use a local 4096-word scratchpad. Both ranges must fit, with nonzero length. Descending addresses protect overlapping copies when the destination lies above the source. |
| `xF300` | Word transform | 1 selects an 8-bit index, 2 accesses the input, 3 reads the output, 4 sets length 1-256, 5 sets the XOR mask and 6 selects pass, byte swap, XOR or bit reversal (0-3). The pipeline processes words starting at index 0. |
| `xF400` | UART | Offset 0 reports TX busy, RX valid, framing error, overrun and RX busy in bits 0-4 respectively. Clear bits 1-3 by writing ones. Write a byte at 1 to transmit when idle, read 1 for the most recent received byte. Offset 2 sets clocks per bit when idle, default 16, minimum 4. The receiver samples 8N1 frames in the middle of each bit. |
| `xF500` | Programmable MBIST | 1 sets the background pattern P. Offset 2 sets length 1-256. Read 3-5 for the first failing address, expected word and observed word. Offset 6 reports the current index. The test performs ascending writes of P, ascending reads of P and writes of its inverse, descending reads of the inverse and writes of P, then ascending reads of P. |

Megatron uses MMIO for line-scan samples, five capture banks, five output banks and one histogram bank. Each command clears all 256 bins and counts the raw input intensities. DMA owns 16 banks and the transform engine owns two. MBIST exercises a single dedicated SRAM destructively. It takes seven clocks per tested word. The testbench injects one bad read at the SRAM output and checks the diagnostic registers. Full-chip scan insertion and fault coverage require a separate DFT flow.

## File guide

| Path | Contents |
|---|---|
| [rtl/](rtl/) | Eleven Verilog sources for the top level, processor, crossing bridge, SRAM wrapper, AES engine and controller, image processor, DMA, transform, UART and MBIST |
| [firmware/](firmware/) | Assembly and hex pairs for the sum, control-flow and MMIO tests |
| [verification/](verification/) | Five SystemVerilog testbenches and the LC3 assembler |
| [constraints/](constraints/) and [power/](power/) | Hierarchical SDC and nine-domain UPF |
| [flow/](flow/) | Yosys mapping, Liberty simulation model generation, DEF import and [commercial Tcl and Python scripts](flow/40nm/) |
| [netlist/](netlist/) | Hierarchical mapped Verilog and compressed Yosys flat JSON |
| [pdk/](pdk/) | SRAM and logic simulation models, upstream license and checksums for the external Liberty, LEF, standard-cell GDS and routing files |
| [database/](database/) | SQLite tables for instances, pins, nets, ports, placement demand and build metadata |
| [physical/](physical/) | Placed DEF, four GDSII streams, five KLayout layer palettes and demand limits |
| [reports/](reports/) | RTL and gate logs, VCD traces, pin comparison, synthesis checks, area, placement, clock and mesh summaries |
| [scripts/](scripts/) | Placement and refinement, GDS and DEF exporters, clock and power planning, waveform rendering, trace comparison and STA extraction |
| [docs/](docs/) | SVG flow diagram, five KLayout captures and two waveform SVGs embedded here |
| [run.py](run.py), [Makefile](Makefile), [requirements.txt](requirements.txt) | Build entry points and Python dependencies |
| [SHA256SUMS](SHA256SUMS) | Checksums for the distributed files before regeneration |

## Design references and library credits

- [RV Skills physical design course](https://rv-skills.com/courses/physical-design) and the [AGNI Design Manual](https://www.scribd.com/document/921663801/Agni-Design-Manual), particularly the architecture and physical targets. The public training materials describe the reference design.
- [AGNI project procedure](https://www.scribd.com/document/921663744/Agni-Project-Procedure), [power intent](https://www.scribd.com/document/921663746/Agni-Rtl-Upf) and [power network strategy](https://www.scribd.com/document/921663795/Agni-Power-Network-Strategy) provide context for the implementation sequence and power domains.
- The open technology files come from the [Nangate45 platform in OpenROAD-flow-scripts](https://github.com/The-OpenROAD-Project/OpenROAD-flow-scripts/tree/ab3f839e9229a2276ae3d50084233c7431d7bd2b/flow/platforms/nangate45). See the [upstream description](pdk/nangate45/README.md) and [license](pdk/nangate45/LICENSE). This research library is non-manufacturable. The SRAM has Liberty and LEF views. Its Verilog behavior and KLayout abstract are supplied here for simulation and placement.

