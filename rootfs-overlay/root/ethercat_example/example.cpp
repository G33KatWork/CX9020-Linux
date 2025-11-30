#include <errno.h>
#include <signal.h>
#include <stdio.h>
#include <string.h>
#include <sys/resource.h>
#include <sys/time.h>
#include <sys/types.h>
#include <unistd.h>
#include <time.h>
#include <sys/mman.h>
#include <malloc.h>

#include "ecrt.h"

// Application parameters
#define FREQUENCY 1000  // Task frequency in Hz
#define PERIOD_NS (1000000000 / FREQUENCY)
#define BLINK_FREQUENCY 1  // LED blink frequency in Hz
#define BLINK_CYCLES (FREQUENCY / BLINK_FREQUENCY / 2)  // Half period in cycles

// EtherCAT
static ec_master_t *master = NULL;
static ec_master_state_t master_state = {};

static ec_domain_t *domain1 = NULL;
static ec_domain_state_t domain1_state = {};

static ec_slave_config_t *sc_dig_in = NULL;
static ec_slave_config_state_t sc_dig_in_state = {};

static ec_slave_config_t *sc_dig_out = NULL;
static ec_slave_config_state_t sc_dig_out_state = {};

// Process data
static uint8_t *domain1_pd = NULL;

// Slave configuration
#define DigInSlave01_Pos  0, 0
#define DigOutSlave01_Pos 0, 1

#define Beckhoff_EL1008 0x00000002, 0x03f03052
#define Beckhoff_EL2008 0x00000002, 0x07d83052

// Offsets for PDO entries - we'll access all 8 channels as one byte
static unsigned int off_dig_in;
static unsigned int off_dig_out;

// Your slave configuration from the header file
extern ec_pdo_entry_info_t slave_0_pdo_entries[];
extern ec_pdo_info_t slave_0_pdos[];
extern ec_sync_info_t slave_0_syncs[];
extern ec_pdo_entry_info_t slave_1_pdo_entries[];
extern ec_pdo_info_t slave_1_pdos[];
extern ec_sync_info_t slave_1_syncs[];

const static ec_pdo_entry_reg_t domain1_regs[] = {
    // We register just the first channel of each, but the domain will contain all 8 bits
    {DigInSlave01_Pos, Beckhoff_EL1008, 0x6000, 0x01, &off_dig_in},
    {DigOutSlave01_Pos, Beckhoff_EL2008, 0x7000, 0x01, &off_dig_out},
    {}
};

/*****************************************************************************/

void check_domain1_state(void)
{
    ec_domain_state_t ds;

    ecrt_domain_state(domain1, &ds);

    if (ds.working_counter != domain1_state.working_counter) {
        printf("Domain1: WC %u.\n", ds.working_counter);
    }
    if (ds.wc_state != domain1_state.wc_state) {
        printf("Domain1: State %u.\n", ds.wc_state);
    }

    domain1_state = ds;
}

void check_master_state(void)
{
    ec_master_state_t ms;

    ecrt_master_state(master, &ms);

    if (ms.slaves_responding != master_state.slaves_responding) {
        printf("%u slave(s).\n", ms.slaves_responding);
    }
    if (ms.al_states != master_state.al_states) {
        printf("AL states: 0x%02X.\n", ms.al_states);
    }
    if (ms.link_up != master_state.link_up) {
        printf("Link is %s.\n", ms.link_up ? "up" : "down");
    }

    master_state = ms;
}

void check_slave_config_states(void)
{
    ec_slave_config_state_t s;

    ecrt_slave_config_state(sc_dig_in, &s);

    if (s.al_state != sc_dig_in_state.al_state) {
        printf("EL1008: State 0x%02X.\n", s.al_state);
    }
    if (s.online != sc_dig_in_state.online) {
        printf("EL1008: %s.\n", s.online ? "online" : "offline");
    }
    if (s.operational != sc_dig_in_state.operational) {
        printf("EL1008: %soperational.\n", s.operational ? "" : "Not ");
    }

    sc_dig_in_state = s;

    ecrt_slave_config_state(sc_dig_out, &s);

    if (s.al_state != sc_dig_out_state.al_state) {
        printf("EL2008: State 0x%02X.\n", s.al_state);
    }
    if (s.online != sc_dig_out_state.online) {
        printf("EL2008: %s.\n", s.online ? "online" : "offline");
    }
    if (s.operational != sc_dig_out_state.operational) {
        printf("EL2008: %soperational.\n", s.operational ? "" : "Not ");
    }

    sc_dig_out_state = s;
}

/*****************************************************************************/

void cyclic_task()
{
    static int counter = 0;
    static int blink_state = 0;
    static uint8_t last_inputs = 0;
    uint8_t current_inputs;
    uint8_t outputs;

    // Receive process data
    ecrt_master_receive(master);
    ecrt_domain_process(domain1);

    // Check process data state
    check_domain1_state();

    // Read all 8 input channels as one byte
    current_inputs = EC_READ_U8(domain1_pd + off_dig_in);
    
    // Check for input changes on each bit and print them
    for (int i = 0; i < 8; i++) {
        uint8_t current_bit = (current_inputs >> i) & 0x01;
        uint8_t last_bit = (last_inputs >> i) & 0x01;
        
        if (current_bit != last_bit) {
            printf("Input CH%d changed: %d -> %d\n", 
                   i + 1, last_bit, current_bit);
        }
    }
    last_inputs = current_inputs;

    // Toggle LED state every BLINK_CYCLES for channel 1 (bit 0)
    if (counter++ >= BLINK_CYCLES) {
        counter = 0;
        blink_state = !blink_state;
    }

    // Build output byte:
    // Bit 0 (CH1): Blinking LED
    // Bits 1-7 (CH2-8): Mirror input bits 1-7 (CH2-8)
    outputs = (current_inputs & 0xFE) | (blink_state ? 0x01 : 0x00);

    // Write all 8 output channels as one byte
    EC_WRITE_U8(domain1_pd + off_dig_out, outputs);

    // Send process data
    ecrt_domain_queue(domain1);
    ecrt_master_send(master);
}

/****************************************************************************/

int main(int argc, char **argv)
{
    printf("Starting EtherCAT LED blink demo with input monitoring...\n");

    // Request EtherCAT master
    master = ecrt_request_master(0);
    if (!master) {
        fprintf(stderr, "Failed to request master.\n");
        return -1;
    }

    // Create domain
    domain1 = ecrt_master_create_domain(master);
    if (!domain1) {
        fprintf(stderr, "Failed to create domain.\n");
        return -1;
    }

    // Configure input slave (EL1008)
    if (!(sc_dig_in = ecrt_master_slave_config(master, DigInSlave01_Pos, Beckhoff_EL1008))) {
        fprintf(stderr, "Failed to get input slave configuration.\n");
        return -1;
    }

    // Configure PDOs for input slave
    if (ecrt_slave_config_pdos(sc_dig_in, EC_END, slave_0_syncs)) {
        fprintf(stderr, "Failed to configure input PDOs.\n");
        return -1;
    }

    // Configure output slave (EL2008)
    if (!(sc_dig_out = ecrt_master_slave_config(master, DigOutSlave01_Pos, Beckhoff_EL2008))) {
        fprintf(stderr, "Failed to get output slave configuration.\n");
        return -1;
    }

    // Configure PDOs for output slave
    if (ecrt_slave_config_pdos(sc_dig_out, EC_END, slave_1_syncs)) {
        fprintf(stderr, "Failed to configure output PDOs.\n");
        return -1;
    }

    // Register PDO entries
    if (ecrt_domain_reg_pdo_entry_list(domain1, domain1_regs)) {
        fprintf(stderr, "PDO entry registration failed!\n");
        return -1;
    }

    // Activate master
    if (ecrt_master_activate(master)) {
        fprintf(stderr, "Failed to activate master.\n");
        return -1;
    }

    // Get process data pointer
    if (!(domain1_pd = ecrt_domain_data(domain1))) {
        fprintf(stderr, "Failed to get domain data pointer.\n");
        return -1;
    }

    printf("Master activated. Starting cyclic operation...\n");
    printf("Output CH1: Blinking at 1 Hz\n");
    printf("Output CH2-8: Mirror Input CH2-8\n");
    printf("Press Ctrl+C to stop.\n\n");

    // Cyclic loop
    struct timespec wakeup_time;
    clock_gettime(CLOCK_MONOTONIC, &wakeup_time);

    while (1) {
        wakeup_time.tv_nsec += PERIOD_NS;
        while (wakeup_time.tv_nsec >= 1000000000) {
            wakeup_time.tv_nsec -= 1000000000;
            wakeup_time.tv_sec++;
        }
        clock_nanosleep(CLOCK_MONOTONIC, TIMER_ABSTIME, &wakeup_time, NULL);

        cyclic_task();

        // Check states periodically (every second)
        static int check_counter = 0;
        if (++check_counter >= FREQUENCY) {
            check_counter = 0;
            check_master_state();
            check_slave_config_states();
        }
    }

    return 0;
}
