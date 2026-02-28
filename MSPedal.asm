;-------------------------------------------------------------------------------
; MSPedal
; Author: Adam Houtenville

; TODO: TX_ISR Logic is wrong. It doesn't really mean much to you.
;		The latch needs to be triggered when the data is shifted out
;		NOT when txbuff is ready.
;		The SPI and CPU clocks are the same source, so just raise the sync pin
;		like 32 cycles later or something.
;		It doesn't really matter, the DAC writes are not the main timing
;		constraint anymore.
; 		Maybe another timer ISR to schedule the latch or just hard code it
;		to save cycles.
;		There is still a lot of dead time so an ISR would be fine.

; TODO: Fix Cycle timing:
;		Cycle timing doesnt really matter. The DAC writes and ADC samples are spaced well enough

; TODO: Implement UCBUSY polling based SPI transfer
; TODO: Test SPI transfer on SCOPE
;-------------------------------------------------------------------------------
; Comment Structure
;-------------------------------------------------------------------------------

; Me going crazy at 12:00am writing notes on how the notes are written

; instruction ; cycle count; notes
;								; notes cont.
; instruction...


;-------------------------------------------------------------------------------
; SPI Configuration
;-------------------------------------------------------------------------------
; Master mode
; Inactive Low
; UART MODE?
; SMCLK full speed divisor = 1
;
;-------------------------------------------------------------------------------
; Timing Constraints
;-------------------------------------------------------------------------------
; Main Constraint: ADC Settling time
;		ADC Settling time = 30us = 720 cycles
; 		Call it an even 30mHz sample rate for an even 800 cycles

;-------------------------------------------------------------------------------
; Timing (Worst Case: All Effects + Delay + One Buffer Wrap)
;-------------------------------------------------------------------------------
; Ignore first fall through (No sample so nothing really happens)
; Sample ISR:
; 		Total Cycles: 46
;		DAC Write at: 23
;
; TX_ISR (Follows Immediately after):
;		Total Cycles: 16
;
; [ Subtotal: 62 ]
;
; Effect Loop:
; 		Increment Pointers:
;				Cycle Total: 12 (Because of offset only one can wrap at a time)
;		Fuzz:
;				Cycle Total (Including Check): 23
;
; [ Subtotal: 85 ]
;


;-------------------------------------------------------------------------------
; GPIO USE
;-------------------------------------------------------------------------------
; P1.7: DAC Synch Pin : Latched in TX_ISR
; P1.6: Delay Enabler : Checked DELAY_ISR
; P1.4: Fuzz Enabler : Checked Effect Loop (EFFECT_1_CHECK)

;-------------------------------------------------------------------------------
; Register use
;-------------------------------------------------------------------------------
; !!!!!!!!!!!!!!!!!!!!!!!!!!!!
; R5: Status Register for Effect Application loop (>_<) Don't Touch (>_<)
; Any use of this register risks breaking everthing
; Again probably just don't touch it!

;   BIT0: New Sample Ready Flag
;     	1 = Yes: Set by SAMPLE_ISR when a new sample is taken in
;     	0 = No: Cleared before effects are applied by Effect Application Loop

;	BIT1: Delay Output Ready: Used to time DAC outputs based on manucfacturer provided 12us settling time
;		1 = Yes: Set by timer B interrupt
;		0 = No:
;
; !!!!!!!!!!!!!!!!!!!!!!!!!!!!
;
;
; R6: Fuzz Level
;		- Add peripheral to change?
; 		- Pro: More functionality
;		- Con: More production cost and debounce might be a headache.
;			   You would have to schedule when to read the button and honestly
;				the timing is already pretty complex.
;				The pedal is supposed to be cheap as dirt anyway so lack of functionality isnt necessarily bad.
;
;
;===============================================================================
; Pointers

; R7: Delay Input Pointer:
;	Memory space filled at this location in SAMPLE_ISR
; R8: Delay Output Pointer
;	Memory is read from this location in DELAY_ISR

; R7 trails one stored sample behind R8 and is synched to it
; [Sample 0] [Sample 1] [Sample 2] [Sample 3] [Sample 4] [R7: Write] [R8: Read]...

; Timing: [Write] - [Increment] - [Read] - [Write] - [Increment] - [Read]
;===============================================================================
;

; R9: DAC OUTPUT High Byte
; R10: DAC OUTPUT Low Byte

; R11:  Accumulator for Fuzz Effect

; ADC Sample Frame Registers (ONLY EVER 12 BITS)
; R12: Sample Frame 1
; R13: Sample Frame 2
; R14: Sample Frame 3
; R15: Sample Frame 4
;
;
;
;-------------------------------------------------------------------------------
            .cdecls C,LIST,"msp430fr2355.h"       ; Include device header file
            
;-------------------------------------------------------------------------------
            .def    RESET                   ; Export program entry-point to
                                            ; make it known to linker.
;-------------------------------------------------------------------------------
			.bss	DELAY_BUFFER, 2800	; Delay bufer space in SRAM

; Annoyingly FRAM is too slow and non-deterministic
; for audio.
; Its almost like this chip is not designed for this (;-;)

; Delay buffer in real time ~ 35ms
; I pulled that calculation out of Copilots...
; So take it with a grain of salt




            .text

            								; Assemble into program memory.
            .retain                         ; Override ELF conditional linking
                                            ; and retain current section.
            .retainrefs                     ; And retain any sections that have
                                            ; references to current section.




;-------------------------------------------------------------------------------
RESET       mov.w   #__STACK_END,SP         ; Initialize stackpointer
StopWDT     mov.w   #WDTPW|WDTHOLD,&WDTCTL  ; Stop watchdog timer


;-------------------------------------------------------------------------------
; Setup (DON'T TOUCH)
;-------------------------------------------------------------------------------

	; Clock Setup

			mov		#DCORSEL_7, &CSCTL1			; Set DCO to 24mHz
			mov		#SELMS__DCOCLKDIV, &CSCTL4	; Set as source
			mov		#DIVM__1 + DIVS__1, &CSCTL3	; Set Dividers
			mov		#0, &CSCTL0					; Lock the Clock (I'm a poet and i didnt know it)



	; Register Initialization
			mov 	#0, R5
			mov 	#0, R6

			mov 	#DELAY_BUFFER + 2, R7		; + 2 UNNECESSARY?
			mov 	#DELAY_BUFFER + 4, R8

			mov 	#0, R9
			mov 	#0, R10
			mov 	#0, R11
			mov 	#0, R12
			mov 	#0, R13
			mov 	#0, R14
			mov 	#0, R15


	; Timer Setup for ADC Sample Rate


			mov		#0, &TB0CCR1			; This will be filled when delay is enabled

			mov		#CCIE, &TB0CCTL0			; enable CCR0 interrupt
			mov		#TBSSEL__SMCLK + MC__UP + TBCLR, &TB0CTL


	; DAC Sync Pin
			bis.b	#BIT7, &P1DIR			; Set P1.7 as output
			bic.b	#BIT7, &P1OUT			; Ensure it is held low

	; SPI Setup
			bis		#UCSWRST, &UCA0CTLW0	; Hold in reset

			mov		#UCMST__MASTER + UCCKPL__LOW + UCMODE_0 + UCSSEL_3 + UCSYNC_1 + UCCKPH_1 + UCMSB_1, &UCA0CTLW0 ; See SPI configuration block
			mov		#1, &UCA0BRW	; Baud Rate = SMCLK = 24mHz

			;SPI pinout
			bic		#BIT5, &P1SEL1
			bic		#BIT6, &P1SEL1
			bic		#BIT7, &P1SEL1

			bis		#BIT5, &P1SEL0
			bis		#BIT6, &P1SEL0
			bis		#BIT7, &P1SEL0
			bic		#UCSWRST, &UCA0CTLW0



	; ADC Setup
			bic		#ADCENC, &ADCCTL0
			mov		#ADCSHT_11 + ADCON, &ADCCTL0
			mov		#ADCSHP + ADCSHS_0 + ADCCONSEQ_2 + ADCSSEL_3, &ADCCTL1
			mov		#ADCRES_2, &ADCCTL2
			mov.b	#ADCINCH_0, &ADCMCTL0
			bis		#ADCENC, &ADCCTL0


	; SWITCH SETUP

		; FUZZ BUTTON = P1.4
			bic.b	#BIT4, &P1DIR			; Set P1.4 as an input
			bis.b	#BIT4, &P1REN			; select internal resistor
			bis.b	#BIT4, &P1OUT			; and make it a pullup

		; DELAY BUTTON = P1.6
			bic.b	#BIT6, &P1DIR			; Set P1.6 as an input
			bis.b	#BIT6, &P1REN			; select internal resistor
			bis.b	#BIT6, &P1OUT			; and make it a pullup



INITIALIZE_SAMPLE_TIMER
			mov		#800, &TB0CCR0			; 24mHz / 30kHz ~ 800 (Cycle Budget)
											; This is to give time for the 30us settling time of the ADC
											; 30us at 24mHz = 720 cycles
											; 80 cycles as a safety buffer


			nop
			bis   #GIE, SR          ; Enable global interrupts
			nop
;-------------------------------------------------------------------------------
; Effect Application Loop:
; Flow:
	; Clears BIT0 of R5 (see Register Use)
	; Checks if the periferal (called selector in comments) has driven its
	; gpio pin high.
	; If it has, the effect is applied.
	; If it has not it skips to the next effect check
	; When all effects have been checked, it gets stuck in a loop checking if
	; new sample is ready.
	; When a new sample is taken in BIT0 of R5 gets cleared by the ISR
		; (see Sample Intake)
	; This unlocks the loop and it starts again from ENTRY
;-------------------------------------------------------------------------------
EFFECT_SELECTOR_ENTRY

			bic.b	#BIT0, R5 ; 2	; Clears New Sample Ready status bit
									; (See register use and Effect Application Loop => Flow)

INCREMENT_OUPUT_POINTER
			add 	#2, R8 ; 1 (Uses Constant Generator)
			cmp		#DELAY_BUFFER + 2798, R8 ; 2
			jlo		INCREMENT_INPUT_POINTER	; 2

RESET_OUPUT_POINTER
			mov		#DELAY_BUFFER + 2, R8 ; 2	; Wrap R8 around memory space

INCREMENT_INPUT_POINTER
			add		#2, R7 ; 1
			cmp		#DELAY_BUFFER + 2798, R7 ; 2
			jlo		EFFECT_1_CHECK ; 2

RESET_INPUT_POINTER
			mov		#DELAY_BUFFER + 2, R7 ; 2	; Wrap R7 around memory space


EFFECT_1_CHECK	; Fuzz

			bit.b	#BIT4, &P1IN ; 4 	; Check GPIO-IN for Effect 1 Selector
			jz		EFFECT_SELECTOR_LOOP ; 2 ; Skip if not HIGH


EFFECT_1

			call	#FUZZ_SUB ; 4



EFFECT_SELECTOR_LOOP

			bit.b	#BIT0, R5 ; Exit conditional on a new sample being ready
									; see Effect Aplication loop => Flow


			jz		EFFECT_SELECTOR_LOOP
			jmp 	EFFECT_SELECTOR_ENTRY


;-------------------------------------------------------------------------------
;Effect Subroutines
;-------------------------------------------------------------------------------
; Fuzz:
	; Clears Accumulator register (R11)
	; Sums the 12 bit frames into R11
	; Shifts R11 twice to divide by 4
	; Subtracts R6 (Fuzz intensity) from R11
	; Moves R11 to R9 (DAC Output Register)



FUZZ_SUB ; 4

		mov		#0, R11 ; 1

		add		R15, R11 ; 1
		add		R14, R11 ; 1
		add		R13, R11 ; 1
		add		R12, R11 ; 1

		rra		R11 ; 1
		rra		R11 ; 1

		sub		R6, R11 ; 1

		mov		R11, R9 ; 1


FUZZ_EXIT

		ret ; 4


;-------------------------------------------------------------------------------
; Sample Intake (ISR)
; Fills Delay Space
; Outputs R9 to the DAC
; Sets Delay Timer
; Stores previous 4 samples from the ADC
; Sets BIT0 of R5
	; If you have read this far and don't know what that means
	; Please read my comments
		; Especially the Register Use block
	; I worked really hard on them (;-;)

; I know handling the output and pointer incrementation here is a bit heavy for an ISR
; However, is is a good way to maintain the scheduled delay.
; I know exactly when the outputs are done
; I also put the incrementation in here because I need to waiti for the SPI to latch anyway.
; It just so happens to line up and give enough time for the data to go out.
;-------------------------------------------------------------------------------
SAMPLE_ISR	; 6

			mov		R9, 0(R7) ; 4 cyc	; Store the latest processed sample
										; R9 gets borked by the output section but
										; by the time the next sample is ready
										; it gets filled by the effect loop

NEW_SAMPLE
			; Smooth Sampling : Used in fuzz effect
			mov		R15, R14	; 1
			mov		R14, R13	; 1
			mov		R13, R12	; 1
			mov		&ADCMEM0, R15 ; 3
			bis.w   #ADCSC, &ADCCTL0

OUTPUT
			mov		R9, R6	; 1  	; Copy sample for masking
									; R12 gets smashed by NEW_SAMPLE anyway

			swpb	R9 ; 1			; Only the low byte is written to the DAC
									; No need to mask

			bic.b	#BIT7, &P1OUT ; 5		; Drive SYNC pin LOW
			; 13; TXISR at 16 + 13 = 29 cycles
			mov		R9, &UCA0TXBUF ; 3	; Write High Byte (Immediately to shift register?)
			mov		R6, &UCA0TXBUF	; 3	; Write Low Byte


SET_DELAY_TIMER	 ; Schedule Delay output
			mov		#400, &TB0CCR1	 ; 5			; Set delay timer to go off in 299 cycles
			mov		#CCIE, &TB0CCTL1 ; 5		; enable CCR1 interrupt



SAMPLE_ISR_EXIT
			bis.b	#BIT0, R5 ; 2
			reti	; 5
; Total cycle cost from interrupt request to finishing return (46) Without loop





;-------------------------------------------------------------------------------
; DELAY
;-------------------------------------------------------------------------------
DELAY_ISR

			bic.b 	#BIT4, &CCTL1		; disable the interupt


			bit.b	#BIT6, &P1IN		; Check if delay periferal is enabled
			jz		DELAY_EXIT

DELAY_OUTPUT

			push	R9

			mov		@R8, R9

			mov		R9, R6			; Copy sample


			swpb	R9

			bic.b	#BIT7, &P1OUT		; Drive SYNC pin LOW
			mov		R9, &UCA0TXBUF_SPI		; Write High Byte
			mov		R12, &UCA0TXBUF_SPI		; Write Low Byte


DELAY_EXIT
			pop		R9
			bic.b	#BIT4, &CCTL1		; disable CCR1 interrupt

			reti


;-------------------------------------------------------------------------------
; Stack Pointer definition
;-------------------------------------------------------------------------------
            .global __STACK_END
            .sect   .stack
            
;-------------------------------------------------------------------------------
; Interrupt Vectors
;-------------------------------------------------------------------------------
            .sect   ".reset"                ; MSP430 RESET Vector
            .short  RESET

            .sect 	TIMER0_B0_VECTOR
            .short 	SAMPLE_ISR

            .sect 	TIMER0_B1_VECTOR
            .short 	DELAY_ISR


