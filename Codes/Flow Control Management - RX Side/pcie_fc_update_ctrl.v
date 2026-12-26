
//======================================================
// PCIe Gen1 / Gen2 Flow Control Update Controller
// Virtual Channel : VC0
//======================================================

module pcie_fc_update_ctrl #(

    // 2500 cycles = 10 us at 250 MHz
    parameter UPDATE_INTERVAL_CYCLES = 2500

)(

    input  wire        clk,
    input  wire        rst_n,
    input  wire        dl_enable,
    input  wire        fc_init_done,

    // Cumulative Posted Credits
    input  wire [7:0]  rx_ph_allocated,
    input  wire [11:0] rx_pd_allocated,

    // Cumulative Non-Posted Credits
    input  wire [7:0]  rx_nph_allocated,
    input  wire [11:0] rx_npd_allocated,

    // Cumulative Completion Credits
    input  wire [7:0]  rx_cplh_allocated,
    input  wire [11:0] rx_cpld_allocated,

    // Transmit UpdateFC DLLP
    output reg  [31:0] tx_dllp,
    output reg         tx_dllp_valid,
    input  wire        tx_dllp_ready

);

    `include "pcie_datalink_defs.vh"


    //==================================================
    // State Definitions
    //==================================================

    localparam [1:0] IDLE          = 2'd0;
    localparam [1:0] FC_UPDATE_P   = 2'd1;
    localparam [1:0] FC_UPDATE_NP  = 2'd2;
    localparam [1:0] FC_UPDATE_CPL = 2'd3;

    reg [1:0] state, next_state;


    //==================================================
    // Internal Registers
    //==================================================

    reg [31:0] update_timer;

    // Snapshot of credits for current UpdateFC group

    reg [7:0]  snap_ph;
    reg [11:0] snap_pd;

    reg [7:0]  snap_nph;
    reg [11:0] snap_npd;

    reg [7:0]  snap_cplh;
    reg [11:0] snap_cpld;


    //==================================================
    // Internal Signals
    //==================================================

    wire credits_changed;
    wire timer_expired;
    wire update_request;
    wire update_start;
    wire tx_done;


    //==================================================
    // Credit Change Detection
    //==================================================

    assign credits_changed =

        (rx_ph_allocated   != snap_ph)   ||
        (rx_pd_allocated   != snap_pd)   ||

        (rx_nph_allocated  != snap_nph)  ||
        (rx_npd_allocated  != snap_npd)  ||

        (rx_cplh_allocated != snap_cplh) ||
        (rx_cpld_allocated != snap_cpld);




    //==================================================
    // DLLP Transmission Handshake
    //==================================================

    assign tx_done = tx_dllp_valid && tx_dllp_ready;
  
  	//==================================================
	// UpdateFC Request and Start Logic
	//==================================================

	assign update_request = credits_changed || timer_expired;

	assign update_start = dl_enable &&
                      fc_init_done &&
                      (state == IDLE) &&
                      update_request;

//==================================================
// Periodic UpdateFC Timer
//==================================================

always @(posedge clk or negedge rst_n)
begin
    if (!rst_n)
        update_timer <= 32'd0;

    else if (!dl_enable || !fc_init_done)
        update_timer <= 32'd0;

    else if (update_start)
        update_timer <= 32'd0;

    else if (!timer_expired)
        update_timer <= update_timer + 1'b1;
end


//==================================================
// Timer Expiration Detection
//==================================================

assign timer_expired =
    (update_timer >= UPDATE_INTERVAL_CYCLES - 1);
  
  
  
    //==================================================
    // Capture Credits for UpdateFC Transmission
    //==================================================

    always @(posedge clk or negedge rst_n)
    begin
        if (!rst_n)
        begin
            snap_ph   <= 8'd0;
            snap_pd   <= 12'd0;

            snap_nph  <= 8'd0;
            snap_npd  <= 12'd0;

            snap_cplh <= 8'd0;
            snap_cpld <= 12'd0;
        end

        else if (!dl_enable || !fc_init_done)
        begin
            snap_ph   <= 8'd0;
            snap_pd   <= 12'd0;

            snap_nph  <= 8'd0;
            snap_npd  <= 12'd0;

            snap_cplh <= 8'd0;
            snap_cpld <= 12'd0;
        end

        else if (update_start)
        begin
            snap_ph   <= rx_ph_allocated;
            snap_pd   <= rx_pd_allocated;

            snap_nph  <= rx_nph_allocated;
            snap_npd  <= rx_npd_allocated;

            snap_cplh <= rx_cplh_allocated;
            snap_cpld <= rx_cpld_allocated;
        end
    end


    //==================================================
    // State Register - Sequential Logic
    //==================================================

    always @(posedge clk or negedge rst_n)
    begin
        if (!rst_n)
            state <= IDLE;

        else if (!dl_enable || !fc_init_done)
            state <= IDLE;

        else
            state <= next_state;
    end


    //==================================================
    // Next State Decoder - Combinational Logic
    //==================================================

    always @(*)
    begin
        next_state = state;

        case (state)

            IDLE:
            begin
                if (update_start)
                    next_state = FC_UPDATE_P;
            end

            FC_UPDATE_P:
            begin
                if (tx_done)
                    next_state = FC_UPDATE_NP;
            end

            FC_UPDATE_NP:
            begin
                if (tx_done)
                    next_state = FC_UPDATE_CPL;
            end

            FC_UPDATE_CPL:
            begin
                if (tx_done)
                    next_state = IDLE;
            end

            default:
            begin
                next_state = IDLE;
            end

        endcase
    end


//======================================================
// UpdateFC DLLP Generation
//======================================================

always @(*)
begin
    tx_dllp       = 32'd0;
    tx_dllp_valid = 1'b0;

    case (state)

        //==============================================
        // Posted Flow Control Update
        //==============================================

        FC_UPDATE_P:
        begin
            tx_dllp       = set_fc_dllp(UpdateFC_P, snap_ph, snap_pd);
            tx_dllp_valid = 1'b1;
        end


        //==============================================
        // Non-Posted Flow Control Update
        //==============================================

        FC_UPDATE_NP:
        begin
            tx_dllp       = set_fc_dllp(UpdateFC_NP, snap_nph, snap_npd);
            tx_dllp_valid = 1'b1;
        end


        //==============================================
        // Completion Flow Control Update
        //==============================================

        FC_UPDATE_CPL:
        begin
            tx_dllp       = set_fc_dllp(UpdateFC_Cpl, snap_cplh, snap_cpld);
            tx_dllp_valid = 1'b1;
        end

        default: ;

    endcase
end

endmodule
