// This file was modified from the original in URP2025-W/DDR2_Memory_Controller (Apache-2.0).

`include "TIME_SCALE.svh"
`include "SAL_DDR_PARAMS.svh"

module SAL_BK_CTRL
(
    // clock & reset
    input                       clk,
    input                       rst_n,

    // timing parameters
    TIMING_IF.MON               timing_if,

    // request from the address decoder
    REQ_IF.DST                  req_if,
    // scheduling interface
    SCHED_IF.BK_CTRL            sched_if,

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

    state_t state, state_n;
    logic [`DRAM_RA_WIDTH-1:0] cur_ra, cur_ra_n;



    // Timer Control Signals
    
    // 1) Main FSM Timer (tRCD, tRP, tRFC, Burst 등 상태 제어용)
    logic cntr_load_en;
    logic [`T_RFC_WIDTH-1:0] cntr_val;   //t_RFC가 제일 크기 때문
    logic cntr_is_zero;

    // 2) tWTR Timer  
    logic wtr_met;           // 1이면 Read

    // 3) Row Open Timer
    logic row_open_expired;  // 1이면 Timeout 

    // 4) tRAS Timer
    logic tras_met;          // 1이면 Precharge
    
    // 5) tRTP Timer
    logic trtp_met; 
    
    // 6) tWR Timer
    logic twr_met; 

    logic trc_met;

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
        .reset_cmd_i   (sched_if.wr_gnt),     // Write 명령 나갈 때 리셋
        .reset_value_i (timing_if.t_wtr_m1),  
        .is_zero_o     (wtr_met)              // 0이 되면(=1) Read 허용
    );

    // [3] Row Open Timer
    SAL_TIMING_CNTR #(.CNTR_WIDTH(`ROW_OPEN_WIDTH)) u_row_open_timer (
        .clk           (clk),
        .rst_n         (rst_n),
        // Hit 발생하면 타이머 초기화 (Row Open 연장)
        .reset_cmd_i   (sched_if.act_gnt | sched_if.rd_gnt | sched_if.wr_gnt),
        .reset_value_i (timing_if.row_open_cnt),
        .is_zero_o     (row_open_expired)
    );

    // [4] tRAS Timer
    SAL_TIMING_CNTR #(.CNTR_WIDTH(`T_RAS_WIDTH)) u_tras_timer (
        .clk           (clk),
        .rst_n         (rst_n),
        .reset_cmd_i   (sched_if.act_gnt),
        .reset_value_i (timing_if.t_ras_m1), 
        .is_zero_o     (tras_met)
    );
    
    // [5] tRTP Timer
    SAL_TIMING_CNTR #(.CNTR_WIDTH(`T_RTP_WIDTH)) u_trtp_timer (
        .clk(clk), 
        .rst_n(rst_n),
        .reset_cmd_i(sched_if.rd_gnt),      // Read 할 때 리셋
        .reset_value_i(timing_if.t_rtp_m1),
        .is_zero_o(trtp_met)                // 1이면 Precharge 가능
    );
    // [6] tWR (Write to Precharge) Timer
    SAL_TIMING_CNTR #(.CNTR_WIDTH(`T_WTP_WIDTH)) u_twr_timer ( 
        .clk           (clk),
        .rst_n         (rst_n),
        .reset_cmd_i   (sched_if.wr_gnt),     // Write 명령 나갈 때 리셋
        .reset_value_i (timing_if.t_wtp_m1), 
        .is_zero_o     (twr_met)              // 1이면 Precharge 가능
    );
    
    SAL_TIMING_CNTR #(.CNTR_WIDTH(`T_RC_WIDTH)) u_trc_timer ( 
        .clk           (clk),
        .rst_n         (rst_n),
        .reset_cmd_i   (sched_if.act_gnt),
        .reset_value_i (timing_if.t_rc_m1), 
        .is_zero_o     (trc_met)
    );
    


    // 3. Sequential Logic
 
    always_ff @(posedge clk or negedge rst_n) begin
        if (!rst_n) begin
            state  <= S_IDLE;
            cur_ra <= 'd0;
        end else begin
            state  <= state_n;
            cur_ra <= cur_ra_n;
        end
    end


    // 4. Combinational Logic

    always_comb begin
        // Default Values
        state_n          = state;
        cur_ra_n         = cur_ra;

        ref_gnt_o        = 1'b0;
        req_if.ready     = 1'b0;

        sched_if.act_gnt = 1'b0;
        sched_if.rd_gnt  = 1'b0;
        sched_if.wr_gnt  = 1'b0;
        sched_if.pre_gnt = 1'b0;
        sched_if.ref_gnt = 1'b0;
        
        sched_if.ba      = 'h0; 
        sched_if.ra      = req_if.ra;
        sched_if.ca      = req_if.ca;
        sched_if.id      = req_if.id;
        sched_if.len     = req_if.len;

        cntr_load_en     = 1'b0;
        cntr_val         = 'd0;

        
 
        // FSM Logic
        case (state)
            S_IDLE: begin
                // Refresh 요청 처리 우선
                if (ref_req_i) begin
                    ref_gnt_o        = 1'b1;       
                    sched_if.ref_gnt = 1'b1;       

                    cntr_load_en     = 1'b1;
                    cntr_val         = timing_if.t_rfc_m1 - 1; // t_RFC

                    state_n          = S_REFRESHING;
                end
                // Active 요청 처리
                else if (req_if.valid & trc_met) begin 
                    sched_if.act_gnt = 1'b1;
                    cur_ra_n         = req_if.ra;

                    cntr_load_en     = 1'b1;
                    cntr_val         =  timing_if.t_rcd_m1 - 1; //t_RCD
                    
                    state_n          = S_ACTIVATING;
                end
            end

            S_ACTIVATING: begin
                if (cntr_is_zero) state_n = S_BANK_ACTIVE;
            end

            S_BANK_ACTIVE: begin
                // 1. Write Grant
                if (req_if.valid & (req_if.ra == cur_ra) & (req_if.wr == 1'b1)) begin
                    sched_if.wr_gnt = 1'b1;
                    req_if.ready    = 1'b1; 

                    cntr_load_en    = 1'b1;
                    cntr_val        = timing_if.t_ccd_m1 - 1; 

                    state_n         = S_WRITING;
                end
                // 2. Read Grant
                // wtr_met(tWTR 타이머)가 1이어야만 읽기 가능
                else if (req_if.valid & (req_if.ra == cur_ra) & (req_if.wr == 1'b0) & wtr_met) begin
                    sched_if.rd_gnt = 1'b1;
                    req_if.ready    = 1'b1; 

                    cntr_load_en    = 1'b1;
                    cntr_val        = timing_if.t_ccd_m1 - 1;

                    state_n         = S_READING;
                end
                // 3. Precharge Grant (Smart Row Policy)
                    // 1) Row Miss (주소가 다름) or Timeout
                    // 2) tRAS(tras_met)가 만족되어야만 닫을 수 있음
                    // 3) tRTP
                    // 4) tWTP
                else if ( ((req_if.valid & (req_if.ra != cur_ra)) | row_open_expired) & tras_met & trtp_met & twr_met ) begin
                    
                    sched_if.pre_gnt = 1'b1;
                    
                    cntr_load_en     = 1'b1;
                    // tRP 대기
                    cntr_val         = timing_if.t_rp_m1 - 1;
                    
                    state_n          = S_PRECHARGING;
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

endmodule