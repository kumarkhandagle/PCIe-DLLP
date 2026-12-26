`timescale 1ns/1ps

module pcie_rx_seq_checker (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        dl_enable,

    // Inputs from the receive path
    input  wire        rx_tlp_valid,
    input  wire [11:0] rx_seq,
    input  wire        rx_bad_lcrc,

    // Outputs to ACK/NAK Generator
    output reg  [11:0] expected_seq,
    output wire        accept_tlp,
    output wire        duplicate_tlp,
    output wire        sequence_gap,
    output wire        bad_lcrc
);

    ////////////////////////////////////////////////
    // 1. Internal Signals
    ////////////////////////////////////////////////

    wire        new_tlp;
    wire        good_tlp;
    wire [11:0] seq_distance;

    ////////////////////////////////////////////////
    // 2. Validate Incoming TLP
    ////////////////////////////////////////////////

    assign new_tlp = rst_n && dl_enable &&
                     rx_tlp_valid;

    assign bad_lcrc = new_tlp && rx_bad_lcrc;

    assign good_tlp = new_tlp && !rx_bad_lcrc;

    ////////////////////////////////////////////////
    // 3. Calculate Sequence Number Distance
    ////////////////////////////////////////////////

    assign seq_distance = expected_seq - rx_seq;

    ////////////////////////////////////////////////
    // 4. Identify Correct TLP
    ////////////////////////////////////////////////

    assign accept_tlp = good_tlp &&
                        (seq_distance == 12'd0);

    ////////////////////////////////////////////////
    // 5. Identify Duplicate TLP
    ////////////////////////////////////////////////

    assign duplicate_tlp = good_tlp &&
                           (seq_distance != 12'd0) &&
                           (seq_distance <= 12'd2048);

    ////////////////////////////////////////////////
    // 6. Identify Sequence Gap
    ////////////////////////////////////////////////

    assign sequence_gap = good_tlp &&
                          (seq_distance > 12'd2048);

    ////////////////////////////////////////////////
    // 7. Update Expected Sequence Number
    ////////////////////////////////////////////////

    always @(posedge clk or negedge rst_n) begin

        if (!rst_n)
            expected_seq <= 12'd0;

        else if (!dl_enable)
            expected_seq <= 12'd0;

        else if (accept_tlp)
            expected_seq <= expected_seq + 12'd1;

    end

endmodule