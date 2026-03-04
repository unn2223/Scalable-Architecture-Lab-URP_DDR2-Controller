// This file was modified from the original in URP2025-W/DDR2_Memory_Controller (Apache-2.0).

`include "TIME_SCALE.svh"
`include "SAL_DDR_PARAMS.svh"

module SAL_BK_CTRL
#(
    parameter                   BK_ID   = 0
)
(
    // clock & reset
    input                       clk,
    input                       rst_n,

    // timing parameters
    TIMING_IF.MON               timing_if,

    // request from the address decoder
    REQ_IF.DST                  req_if,

    // request to the scheduler
    output  bk_req_t            bk_reqs,
    input   bk_gnt_t            bk_gnts,
    
    // per-bank auto-refresh requests
    input   wire                ref_req_i,
    output  logic               ref_gnt_o
);



    // 1. Internal Signals & State

    typedef enum logic [2:0] {
        S_IDLE,
        S_ACTIVATING,
        S_BANK_ACTIVE,
        S_READING,
        S_WRITING,
        S_PRECHARGING,
        S_REFRESHING
    } state_t;

    state_t                     state, state_n;
    dram_ra_t                   cur_ra, cur_ra_n;

    // Timer Control Signals
    // 1) Main FSM Timer (tRCD, tRP, tRFC, tCCD)
    logic                       cntr_load_en;
    logic [`T_RFC_WIDTH-1:0]     cntr_val;
    logic                       cntr_is_zero;

    // 2) tWTR Timer
    logic                       wtr_met;

    // 3) Row Open Timer
    logic                       row_open_expired;

    // 4) tRAS Timer
    logic                       tras_met;

    // 5) tRTP Timer
    logic                       trtp_met;

    // 6) tWR Timer
    logic                       twr_met;

    // 7) tRC Timer
    logic                       trc_met;

    // 2. Timer Instances

    // [1] Main Timer: RFC, RP, RCD, CCD
    SAL_TIMING_CNTR #(.CNTR_WIDTH(8)) u_timer (
        .clk           (clk),
        .rst_n         (rst_n),
        .reset_cmd_i   (cntr_load_en),
        .reset_value_i (cntr_val),
        .is_zero_o     (cntr_is_zero)
    );

    // [2] tWTR Timer
    SAL_TIMING_CNTR #(.CNTR_WIDTH(`T_WTR_WIDTH)) u_wtr_timer (
        .clk           (clk),
        .rst_n         (rst_n),
        .reset_cmd_i   (bk_gnts.wr_gnt),
        .reset_value_i (timing_if.t_wtr_m1),
        .is_zero_o     (wtr_met)
    );

    // [3] Row Open Timer
    SAL_TIMING_CNTR #(.CNTR_WIDTH(`ROW_OPEN_WIDTH)) u_row_open_timer (
        .clk           (clk),
        .rst_n         (rst_n),
        .reset_cmd_i   (bk_gnts.act_gnt | bk_gnts.rd_gnt | bk_gnts.wr_gnt),
        .reset_value_i (timing_if.row_open_cnt),
        .is_zero_o     (row_open_expired)
    );

    // [4] tRAS Timer
    SAL_TIMING_CNTR #(.CNTR_WIDTH(`T_RAS_WIDTH)) u_tras_timer (
        .clk           (clk),
        .rst_n         (rst_n),
        .reset_cmd_i   (bk_gnts.act_gnt),
        .reset_value_i (timing_if.t_ras_m1),
        .is_zero_o     (tras_met)
    );

    // [5] tRTP Timer
    SAL_TIMING_CNTR #(.CNTR_WIDTH(`T_RTP_WIDTH)) u_trtp_timer (
        .clk           (clk),
        .rst_n         (rst_n),
        .reset_cmd_i   (bk_gnts.rd_gnt),
        .reset_value_i (timing_if.t_rtp_m1),
        .is_zero_o     (trtp_met)
    );

    // [6] tWR (Write to Precharge) Timer
    SAL_TIMING_CNTR #(.CNTR_WIDTH(`T_WTP_WIDTH)) u_twr_timer (
        .clk           (clk),
        .rst_n         (rst_n),
        .reset_cmd_i   (bk_gnts.wr_gnt),
        .reset_value_i (timing_if.t_wtp_m1),
        .is_zero_o     (twr_met)
    );

    // [7] tRC Timer
    SAL_TIMING_CNTR #(.CNTR_WIDTH(`T_RC_WIDTH)) u_trc_timer (
        .clk           (clk),
        .rst_n         (rst_n),
        .reset_cmd_i   (bk_gnts.act_gnt),
        .reset_value_i (timing_if.t_rc_m1),
        .is_zero_o     (trc_met)
    );

    // 3. Sequential Logic

    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state                   <= S_IDLE;
            cur_ra                  <= 'd0;
        end
        else begin
            state                   <= state_n;
            cur_ra                  <= cur_ra_n;
        end
    end

    // 4. Combinational Logic

    always_comb begin
        // Default Values
        state_n                     = state;
        cur_ra_n                    = cur_ra;

        ref_gnt_o                   = 1'b0;
        req_if.ready                = 1'b0;

        bk_reqs                     = '0;
        bk_reqs.ba                  = dram_ba_t'(BK_ID);
        bk_reqs.ra                  = cur_ra;

        if (req_if.valid) begin
            bk_reqs.ra              = req_if.ra;
            bk_reqs.ca              = req_if.ca;
            bk_reqs.seq_num         = req_if.seq_num;
            bk_reqs.id              = req_if.id;
            bk_reqs.len             = req_if.len;
        end

        cntr_load_en                = 1'b0;
        cntr_val                    = 'd0;

        // FSM Logic
        case (state)
            S_IDLE: begin
                // Refresh request
                if (ref_req_i) begin
                    bk_reqs.ref_req = 1'b1;

                    if (bk_gnts.ref_gnt) begin
                        ref_gnt_o    = 1'b1;
                        cntr_load_en = 1'b1;
                        cntr_val     = timing_if.t_rfc_m1 - 1;
                        state_n      = S_REFRESHING;
                    end
                end
                // Activate request
                else if (req_if.valid & trc_met) begin
                    bk_reqs.act_req = 1'b1;

                    if (bk_gnts.act_gnt) begin
                        cur_ra_n     = req_if.ra;
                        cntr_load_en = 1'b1;
                        cntr_val     = timing_if.t_rcd_m1 - 1;
                        state_n      = S_ACTIVATING;
                    end
                end
            end

            S_ACTIVATING: begin
                if (cntr_is_zero) state_n = S_BANK_ACTIVE;
            end

            S_BANK_ACTIVE: begin
                // 1. Write Request
                if (req_if.valid & (req_if.ra == cur_ra) & (req_if.wr == 1'b1)) begin
                    bk_reqs.wr_req = 1'b1;

                    if (bk_gnts.wr_gnt) begin
                        req_if.ready = 1'b1;
                        cntr_load_en = 1'b1;
                        cntr_val     = timing_if.t_ccd_m1 - 1;
                        state_n      = S_WRITING;
                    end
                end
                // 2. Read Request (tWTR met)
                else if (req_if.valid & (req_if.ra == cur_ra) & (req_if.wr == 1'b0) & wtr_met) begin
                    bk_reqs.rd_req = 1'b1;

                    if (bk_gnts.rd_gnt) begin
                        req_if.ready = 1'b1;
                        cntr_load_en = 1'b1;
                        cntr_val     = timing_if.t_ccd_m1 - 1;
                        state_n      = S_READING;
                    end
                end
                // 3. Precharge Request (Smart Row Policy)
                else if (((req_if.valid & (req_if.ra != cur_ra)) | row_open_expired) &
                          tras_met & trtp_met & twr_met) begin
                    bk_reqs.pre_req = 1'b1;

                    if (bk_gnts.pre_gnt) begin
                        cntr_load_en = 1'b1;
                        cntr_val     = timing_if.t_rp_m1 - 1;
                        state_n      = S_PRECHARGING;
                    end
                end
            end

            S_READING: begin
                if (cntr_is_zero) state_n = S_BANK_ACTIVE;
            end

            S_WRITING: begin
                if (cntr_is_zero) state_n = S_BANK_ACTIVE;
            end

            S_PRECHARGING: begin
                if (cntr_is_zero) state_n = S_IDLE;
            end

            S_REFRESHING: begin
                if (cntr_is_zero) state_n = S_IDLE;
            end

            default: state_n = S_IDLE;
        endcase
    end


endmodule // SAL_BK_CTRL
