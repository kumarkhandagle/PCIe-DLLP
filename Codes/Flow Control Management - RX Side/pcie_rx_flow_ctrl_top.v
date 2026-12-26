`include "pcie_flow_ctrl_init.v"
`include "pcie_rx_credit_mgr.v"
`include "pcie_fc_update_ctrl.v"
`include "pcie_fc_tx_mux.v"
//======================================================
// PCIe Gen1 / Gen2 Receiver-Side Flow Control
// Virtual Channel : VC0
//======================================================

module pcie_rx_flow_ctrl #(

    // Initial Posted Credits
    parameter [7:0]  PH   = 8'd8,
    parameter [11:0] PD   = 12'd32,

    // Initial Non-Posted Credits
    parameter [7:0]  NPH  = 8'd4,
    parameter [11:0] NPD  = 12'd4,

    // Initial Completion Credits
    parameter [7:0]  CPLH = 8'd0,
    parameter [11:0] CPLD = 12'd0,

    // Periodic UpdateFC Interval
    parameter UPDATE_INTERVAL_CYCLES = 2500

)(

    input  wire        clk,
    input  wire        rst_n,
    input  wire        dl_enable,

    // Received DLLP
    input  wire [31:0] rx_dllp,
    input  wire        rx_dllp_valid,

    // Received TLP
    input  wire        rx_tlp_valid,

    // Receiver Buffer Release Interface
    input  wire        release_valid,
    input  wire [1:0]  release_type,
    input  wire [7:0]  release_hdr,
    input  wire [11:0] release_data,

    // Outgoing Flow Control DLLP
    output wire [31:0] tx_dllp,
    output wire        tx_dllp_valid,
    input  wire        tx_dllp_ready,

    // Initial Credits Received from Link Partner
    output wire [7:0]  rx_fc_ph,
    output wire [11:0] rx_fc_pd,

    output wire [7:0]  rx_fc_nph,
    output wire [11:0] rx_fc_npd,

    output wire [7:0]  rx_fc_cplh,
    output wire [11:0] rx_fc_cpld,

    // Initialization Status
    output wire        fi1,
    output wire        fi2,
    output wire        fc_init_done

);

    //==================================================
    // Internal Signals - Initialization DLLP
    //==================================================

    wire [31:0] init_dllp;
    wire        init_dllp_valid;
    wire        init_dllp_ready;


    //==================================================
    // Internal Signals - UpdateFC DLLP
    //==================================================

    wire [31:0] update_dllp;
    wire        update_dllp_valid;
    wire        update_dllp_ready;


    //==================================================
    // Internal Signals - Cumulative Allocated Credits
    //==================================================

    wire [7:0]  rx_ph_allocated;
    wire [11:0] rx_pd_allocated;

    wire [7:0]  rx_nph_allocated;
    wire [11:0] rx_npd_allocated;

    wire [7:0]  rx_cplh_allocated;
    wire [11:0] rx_cpld_allocated;


    //==================================================
    // Flow Control Initialization
    //==================================================

    pcie_flow_ctrl_init #(

        .PH   (PH),
        .PD   (PD),

        .NPH  (NPH),
        .NPD  (NPD),

        .CPLH (CPLH),
        .CPLD (CPLD)

    ) flow_ctrl_init_inst (

        .clk            (clk),
        .rst_n          (rst_n),
        .dl_enable      (dl_enable),

        // Received DLLP
        .rx_dllp        (rx_dllp),
        .rx_dllp_valid  (rx_dllp_valid),

        // Received TLP
        .rx_tlp_valid   (rx_tlp_valid),

        // Initialization DLLP
        .tx_dllp        (init_dllp),
        .tx_dllp_valid  (init_dllp_valid),
        .tx_dllp_ready  (init_dllp_ready),

        // Remote Initial Credits
        .rx_fc_ph       (rx_fc_ph),
        .rx_fc_pd       (rx_fc_pd),

        .rx_fc_nph      (rx_fc_nph),
        .rx_fc_npd      (rx_fc_npd),

        .rx_fc_cplh     (rx_fc_cplh),
        .rx_fc_cpld     (rx_fc_cpld),

        // Initialization Status
        .fi1            (fi1),
        .fi2            (fi2),
        .fc_init_done   (fc_init_done)

    );


    //==================================================
    // Receiver Credit Manager
    //==================================================

    pcie_rx_credit_mgr #(

        .PH   (PH),
        .PD   (PD),

        .NPH  (NPH),
        .NPD  (NPD),

        .CPLH (CPLH),
        .CPLD (CPLD)

    ) rx_credit_mgr_inst (

        .clk               (clk),
        .rst_n             (rst_n),
        .dl_enable         (dl_enable),

        // Receiver Buffer Release Interface
        .release_valid     (release_valid),
        .release_type      (release_type),
        .release_hdr       (release_hdr),
        .release_data      (release_data),

        // Cumulative Posted Credits
        .rx_ph_allocated   (rx_ph_allocated),
        .rx_pd_allocated   (rx_pd_allocated),

        // Cumulative Non-Posted Credits
        .rx_nph_allocated  (rx_nph_allocated),
        .rx_npd_allocated  (rx_npd_allocated),

        // Cumulative Completion Credits
        .rx_cplh_allocated (rx_cplh_allocated),
        .rx_cpld_allocated (rx_cpld_allocated)

    );


    //==================================================
    // Flow Control Update Controller
    //==================================================

    pcie_fc_update_ctrl #(

        .UPDATE_INTERVAL_CYCLES (UPDATE_INTERVAL_CYCLES)

    ) fc_update_ctrl_inst (

        .clk               (clk),
        .rst_n             (rst_n),
        .dl_enable         (dl_enable),
        .fc_init_done      (fc_init_done),

        // Cumulative Posted Credits
        .rx_ph_allocated   (rx_ph_allocated),
        .rx_pd_allocated   (rx_pd_allocated),

        // Cumulative Non-Posted Credits
        .rx_nph_allocated  (rx_nph_allocated),
        .rx_npd_allocated  (rx_npd_allocated),

        // Cumulative Completion Credits
        .rx_cplh_allocated (rx_cplh_allocated),
        .rx_cpld_allocated (rx_cpld_allocated),

        // UpdateFC DLLP
        .tx_dllp           (update_dllp),
        .tx_dllp_valid     (update_dllp_valid),
        .tx_dllp_ready     (update_dllp_ready)

    );


    //==================================================
    // Flow Control DLLP Transmission Multiplexer
    //==================================================

    pcie_fc_tx_mux fc_tx_mux_inst (

        .dl_enable         (dl_enable),
        .fc_init_done      (fc_init_done),

        // Initialization DLLP
        .init_dllp         (init_dllp),
        .init_dllp_valid   (init_dllp_valid),
        .init_dllp_ready   (init_dllp_ready),

        // UpdateFC DLLP
        .update_dllp       (update_dllp),
        .update_dllp_valid (update_dllp_valid),
        .update_dllp_ready (update_dllp_ready),

        // Outgoing Flow Control DLLP
        .tx_dllp           (tx_dllp),
        .tx_dllp_valid     (tx_dllp_valid),
        .tx_dllp_ready     (tx_dllp_ready)

    );

endmodule
