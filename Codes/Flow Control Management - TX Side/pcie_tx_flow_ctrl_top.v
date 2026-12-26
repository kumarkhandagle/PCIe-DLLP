//==============================================================================
// PCIe Gen1 / Gen2 Transmitter-Side Flow Control
// Virtual Channel : VC0
//==============================================================================

module pcie_tx_flow_ctrl (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        dl_enable,

    // Initialization Status
    input  wire        fi1,
    input  wire        fc_init_done,

    // Remote Initial Credits
    input  wire [7:0]  rx_fc_ph,
    input  wire [11:0] rx_fc_pd,

    input  wire [7:0]  rx_fc_nph,
    input  wire [11:0] rx_fc_npd,

    input  wire [7:0]  rx_fc_cplh,
    input  wire [11:0] rx_fc_cpld,

    // Received DLLP
    input  wire [31:0] rx_dllp,
    input  wire        rx_dllp_valid,

    // New TLP Request Interface
    input  wire        tlp_valid,
    input  wire [1:0]  tlp_type,
    input  wire [11:0] tlp_data_credits,
    output wire        tlp_ready,

    // Downstream TLP Transmission Interface
    output wire        tlp_tx_valid,
    input  wire        tlp_tx_ready,

    // Flow Control Status
    output wire        tlp_allowed,
    output wire        tlp_accepted
);

    //==========================================================================
    // Cumulative Credit Limits
    //==========================================================================
    wire [7:0]  ph_limit;
    wire [11:0] pd_limit;

    wire [7:0]  nph_limit;
    wire [11:0] npd_limit;

    wire [7:0]  cplh_limit;
    wire [11:0] cpld_limit;

    //==========================================================================
    // Cumulative Consumed Credits
    //==========================================================================
    wire [7:0]  ph_consumed;
    wire [11:0] pd_consumed;

    wire [7:0]  nph_consumed;
    wire [11:0] npd_consumed;

    wire [7:0]  cplh_consumed;
    wire [11:0] cpld_consumed;

    //==========================================================================
    // Infinite Credit Status
    //==========================================================================
    wire ph_infinite;
    wire pd_infinite;

    wire nph_infinite;
    wire npd_infinite;

    wire cplh_infinite;
    wire cpld_infinite;

    wire credits_initialized;

    //==========================================================================
    // Flow Control Update Receiver
    //==========================================================================
    pcie_rx_fc_update rx_fc_update_inst (
        .clk                 (clk),
        .rst_n               (rst_n),
        .dl_enable           (dl_enable),
        .fi1                 (fi1),

        // Remote Initial Credits
        .rx_fc_ph            (rx_fc_ph),
        .rx_fc_pd            (rx_fc_pd),

        .rx_fc_nph           (rx_fc_nph),
        .rx_fc_npd           (rx_fc_npd),

        .rx_fc_cplh          (rx_fc_cplh),
        .rx_fc_cpld          (rx_fc_cpld),

        // Received DLLP
        .rx_dllp             (rx_dllp),
        .rx_dllp_valid       (rx_dllp_valid),

        // Cumulative Credit Limits
        .ph_limit            (ph_limit),
        .pd_limit            (pd_limit),

        .nph_limit           (nph_limit),
        .npd_limit           (npd_limit),

        .cplh_limit          (cplh_limit),
        .cpld_limit          (cpld_limit),

        // Infinite Credit Status
        .ph_infinite         (ph_infinite),
        .pd_infinite         (pd_infinite),

        .nph_infinite        (nph_infinite),
        .npd_infinite        (npd_infinite),

        .cplh_infinite       (cplh_infinite),
        .cpld_infinite       (cpld_infinite),

        .credits_initialized (credits_initialized)
    );

    //==========================================================================
    // Transmitter Credit Manager
    //==========================================================================
    pcie_tx_credit_mgr tx_credit_mgr_inst (
        .clk              (clk),
        .rst_n            (rst_n),
        .dl_enable        (dl_enable),
        .fc_init_done     (fc_init_done),

        // TLP Credit Consumption Interface
        .tlp_accepted     (tlp_accepted),
        .tlp_type         (tlp_type),
        .tlp_data_credits (tlp_data_credits),

        // Cumulative Posted Credits Consumed
        .ph_consumed      (ph_consumed),
        .pd_consumed      (pd_consumed),

        // Cumulative Non-Posted Credits Consumed
        .nph_consumed     (nph_consumed),
        .npd_consumed     (npd_consumed),

        // Cumulative Completion Credits Consumed
        .cplh_consumed    (cplh_consumed),
        .cpld_consumed    (cpld_consumed)
    );

    //==========================================================================
    // Transmitter Flow Control Check
    //==========================================================================
    pcie_tx_fc_check tx_fc_check_inst (
        .dl_enable           (dl_enable),
        .fc_init_done        (fc_init_done),
        .credits_initialized (credits_initialized),

        // Pending TLP Information
        .tlp_type            (tlp_type),
        .tlp_data_credits    (tlp_data_credits),

        // Credit Limits
        .ph_limit            (ph_limit),
        .pd_limit            (pd_limit),

        .nph_limit           (nph_limit),
        .npd_limit           (npd_limit),

        .cplh_limit          (cplh_limit),
        .cpld_limit          (cpld_limit),

        // Consumed Credits
        .ph_consumed         (ph_consumed),
        .pd_consumed         (pd_consumed),

        .nph_consumed        (nph_consumed),
        .npd_consumed        (npd_consumed),

        .cplh_consumed       (cplh_consumed),
        .cpld_consumed       (cpld_consumed),

        // Infinite Credit Status
        .ph_infinite         (ph_infinite),
        .pd_infinite         (pd_infinite),

        .nph_infinite        (nph_infinite),
        .npd_infinite        (npd_infinite),

        .cplh_infinite       (cplh_infinite),
        .cpld_infinite       (cpld_infinite),

        // Flow Control Gating Result
        .tlp_allowed         (tlp_allowed)
    );

    //==========================================================================
    // TLP Transmission Handshake
    //==========================================================================
    assign tlp_tx_valid = rst_n && tlp_valid && tlp_allowed;
    assign tlp_ready    = rst_n && tlp_allowed && tlp_tx_ready;
    assign tlp_accepted = tlp_valid && tlp_ready;

endmodule