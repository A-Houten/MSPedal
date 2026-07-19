# MSPedal Firmware README

## Project Overview
MSPedal is a fully hand‑written, real‑time digital guitar effects pedal built 
on the TI MSP430 microcontroller. The project implements a deterministic audio 
pipeline in pure assembly, using tightly synchronized ADC/DAC sampling and multi‑timer 
interrupt scheduling to guarantee stable, low‑latency audio processing.
Effects such as fuzz and delay are generated through a register‑level DSP chain 
and a circular delay buffer, all designed to operate within strict cycle budgets. 
Hardware behavior—including SPI timing and sample alignment validated using 
oscilloscopes and logic analyzers to ensure reliable performance. 
MSPedal demonstrates how a resource‑constrained microcontroller can function 
as a true embedded DSP engine through careful timing control, efficient memory 
use, and precise hardware‑level programming.

## Key Features
- **30 kHz sampling** with ADC settling and deterministic ISR scheduling.
- **Effects pipeline**
  - Fuzz: Static effect with minimal processing requirements so is implemented
          via a subroutine triggered in the main effect loop
  - Delay effect: Samples are recorded in a memory space and output is scheduled
                  during the sampling ISR to ensure it doesnt overrun the DAC
                  settling time
## Current Status
- **Firmware** — Near Completion: Awaiting Hardware Assembly for Final Testing
  - # Completed Tests:
    - Verified SPI output behaviors and timing characteristics with an oscilloscope
    - Hooked up a guitar to an oscilloscope to verify input signal characteristics
    - Additional profiling to validate timing
  - # TODO:
    - Test ADC configuringation
      - Plan: Use a function generator to ensure signal consistency during testing
        before moving to live testing
        - Awaiting equipment availability
- **Hardware** — Assembled input small signal amplification/biasing circuitry
- **Repository contents** — Assembly source


