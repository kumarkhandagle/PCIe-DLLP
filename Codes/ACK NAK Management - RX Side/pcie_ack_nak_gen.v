`timescale 1ns/1ps

module pcie_ack_nak_gen #(
    parameter integer ACK_LATENCY_CYCLES = 8
)(
    input  wire        clk,
    input  wire        rst_n,
    input  wire        dl_enable,

    // Inputs from RX Sequence Checker
    input  wire        accept_tlp,
    input  wire        duplicate_tlp,
    input  wire        sequence_gap,
    input  wire        bad_lcrc,
    input  wire [11:0] expected_seq,

    // Interface with DLLP Generator
    output wire        ack_nak_valid,
    output reg         ack_nak_is_nak,
    output reg  [11:0] ack_nak_seq,
    input  wire        ack_nak_ready
);

    ////////////////////////////////////////////////
    // 1. Internal Registers and Signals
    ////////////////////////////////////////////////

    reg register_full;
    reg pending_ack;
    reg pending_nak;

    wire ack_timer_expire;
    wire ack_request;
    wire nak_request;

    wire send_ack;
    wire send_nak;
    wire wen_register;

    ////////////////////////////////////////////////
    // 2. ACK Timer
    ////////////////////////////////////////////////

    pcie_ack_timer #(
        .ACK_LATENCY_CYCLES(ACK_LATENCY_CYCLES)
    ) ack_timer_inst (
        .clk               (clk),
        .rst_n             (rst_n),
        .dl_enable         (dl_enable),
        .accept_tlp        (accept_tlp),
        .ack_nak_scheduled (wen_register),
        .ack_due           (ack_timer_expire)
    );

    ////////////////////////////////////////////////
    // 3. ACK and NAK Request Generation
    ////////////////////////////////////////////////

    assign nak_request = bad_lcrc || sequence_gap;

    assign ack_request = duplicate_tlp ||
                         ack_timer_expire;

    ////////////////////////////////////////////////
    // 4. ACK and NAK Scheduling
    ////////////////////////////////////////////////

    assign send_nak = nak_request || pending_nak;

    assign send_ack = ack_request || pending_ack;
  

    assign wen_register = rst_n && dl_enable &&
                          !register_full &&
                          (send_ack || send_nak);

    assign ack_nak_valid = rst_n && dl_enable &&
                           register_full;

    ////////////////////////////////////////////////
    // 5. Pending NAK Management
    ////////////////////////////////////////////////

    always @(posedge clk or negedge rst_n) begin

        if (!rst_n)
            pending_nak <= 1'b0;

        else if (!dl_enable)
            pending_nak <= 1'b0;

        else if (accept_tlp)
            pending_nak <= 1'b0;

        else if (wen_register && send_nak)
            pending_nak <= 1'b0;

        else if (nak_request)
            pending_nak <= 1'b1;

    end

    ////////////////////////////////////////////////
    // 6. Pending ACK Management
    ////////////////////////////////////////////////

    always @(posedge clk or negedge rst_n) begin

        if (!rst_n)
            pending_ack <= 1'b0;

        else if (!dl_enable)
            pending_ack <= 1'b0;

        else if (send_nak)
            pending_ack <= 1'b0;

        else if (wen_register && send_ack)
            pending_ack <= 1'b0;

        else if (ack_request)
            pending_ack <= 1'b1;

    end

    ////////////////////////////////////////////////
    // 7. Output Register Full Management
    ////////////////////////////////////////////////

    always @(posedge clk or negedge rst_n) begin

        if (!rst_n)
            register_full <= 1'b0;

        else if (!dl_enable)
            register_full <= 1'b0;

        else if (wen_register)
            register_full <= 1'b1;

        else if (ack_nak_valid && ack_nak_ready)
            register_full <= 1'b0;

    end

    ////////////////////////////////////////////////
    // 8. ACK and NAK Output Register
    ////////////////////////////////////////////////

    always @(posedge clk or negedge rst_n) begin

        if (!rst_n) begin

            ack_nak_is_nak <= 1'b0;
            ack_nak_seq    <= 12'd0;

        end

        else if (!dl_enable) begin

            ack_nak_is_nak <= 1'b0;
            ack_nak_seq    <= 12'd0;

        end

        else if (wen_register) begin

            // NAK has higher priority
            ack_nak_is_nak <= send_nak;

            // Include currently accepted TLP
            if (accept_tlp)
                ack_nak_seq <= expected_seq;

            else
                ack_nak_seq <= expected_seq - 12'd1;

        end

    end

endmodule