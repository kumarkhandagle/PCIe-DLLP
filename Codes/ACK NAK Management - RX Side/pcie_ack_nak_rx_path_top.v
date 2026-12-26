`timescale 1ns/1ps

module pcie_ack_nak_rx_path #(
    parameter integer ACK_LATENCY_CYCLES = 8
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        dl_enable,

    // Inputs from Receive Path
    input  wire        rx_tlp_valid,
    input  wire [11:0] rx_seq,
    input  wire        rx_bad_lcrc,

    // Output to Transaction Layer
    output wire        accept_tlp,

    // Interface with DLLP Generator
    output wire        ack_nak_valid,
    output wire        ack_nak_is_nak,
    output wire [11:0] ack_nak_seq,
    input  wire        ack_nak_ready
);

    ////////////////////////////////////////////////
    // 1. Internal Signals
    ////////////////////////////////////////////////

    wire [11:0] expected_seq;
    wire        duplicate_tlp;
    wire        sequence_gap;
    wire        bad_lcrc;

    ////////////////////////////////////////////////
    // 2. RX Sequence Checker
    ////////////////////////////////////////////////

    pcie_rx_seq_checker u_rx_seq_checker (
        .clk           (clk),
        .rst_n         (rst_n),
        .dl_enable     (dl_enable),

        .rx_tlp_valid  (rx_tlp_valid),
        .rx_seq        (rx_seq),
        .rx_bad_lcrc   (rx_bad_lcrc),

        .expected_seq  (expected_seq),
        .accept_tlp    (accept_tlp),
        .duplicate_tlp (duplicate_tlp),
        .sequence_gap  (sequence_gap),
        .bad_lcrc      (bad_lcrc)
    );

    ////////////////////////////////////////////////
    // 3. ACK/NAK Generator
    ////////////////////////////////////////////////

    pcie_ack_nak_gen #(
        .ACK_LATENCY_CYCLES(ACK_LATENCY_CYCLES)
    ) u_ack_nak_gen (
        .clk            (clk),
        .rst_n          (rst_n),
        .dl_enable      (dl_enable),

        .accept_tlp     (accept_tlp),
        .duplicate_tlp  (duplicate_tlp),
        .sequence_gap   (sequence_gap),
        .bad_lcrc       (bad_lcrc),
        .expected_seq   (expected_seq),

        .ack_nak_valid  (ack_nak_valid),
        .ack_nak_is_nak (ack_nak_is_nak),
        .ack_nak_seq    (ack_nak_seq),
        .ack_nak_ready  (ack_nak_ready)
    );

endmodule