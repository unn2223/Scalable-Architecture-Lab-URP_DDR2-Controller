module INV (A,Y);
output  Y;
input   A;
not #0.1 (Y,A);
endmodule

module AND2 (A1,A2,Y);
output  Y;
input   A1,A2;
and #0.2 (Y,A2,A1);
endmodule

module AND3 (A1,A2,A3,Y);
output  Y;
input   A1,A2,A3;
and #0.2 (Y,A3,A2,A1);
endmodule

module NAND2 (A1,A2,Y);
output  Y;
input   A1,A2;
nand #0.1 (Y,A2,A1);
endmodule

module NAND3 (A1,A2,A3,Y);
output  Y;
input   A1,A2,A3;
nand #0.1 (Y,A3,A2,A1);
endmodule

module OR2 (A1,A2,Y);
output  Y;
input   A1,A2;
or #0.2 (Y,A2,A1);
endmodule

module OR3 (A1,A2,A3,Y);
output  Y;
input   A1,A2,A3;
or #0.2 (Y,A3,A2,A1);
endmodule


module NOR2 (A1,A2,Y);
output  Y;
input   A1,A2;
nor #0.1 (Y,A2,A1);
endmodule

module NOR3 (A1,A2,A3,Y);
output  Y;
input   A1,A2,A3;
nor #0.1 (Y,A3,A2,A1);
endmodule

module XOR2 (A1,A2,Y);
output  Y;
input   A1,A2;
xor #0.3 (Y,A2,A1);
endmodule

module XOR3 (A1,A2,A3,Y);
output  Y;
input   A1,A2,A3;
xor #0.4 (Y,A3,A2,A1);
endmodule


module XNOR2 (A1,A2,Y);
output  Y;
input   A1,A2;
xnor #0.3 (Y,A2,A1);
endmodule

module XNOR3 (A1,A2,A3,Y);
output  Y;
input   A1,A2,A3;
xnor #0.4 (Y,A3,A2,A1);
endmodule

module MUX21 (A1,A2,S0,Y);
output   Y;
input   A1,A2,S0;
assign #0.3 Y = S0 ? A1 : A2;
endmodule

module DFF (D, RST_n, CLK, Q, QN);
input D, RST_n, CLK;
output reg Q;
output QN;
always@(posedge CLK or negedge RST_n)
    Q <= #0.3 RST_n ? D : 1'b0;
assign QN = ~Q;
endmodule

module DFF_N #(parameter WIDTH = 1) (D, RST_n, CLK, Q, QN);
input [WIDTH-1:0] D;
input RST_n, CLK;
output [WIDTH-1:0] Q;
output [WIDTH-1:0] QN;
genvar i;
generate
    for (i=0; i<WIDTH; i=i+1) begin : dff_loop
        DFF u_dff (.D(D[i]), .RST_n(RST_n), .CLK(CLK), .Q(Q[i]), .QN(QN[i]));
    end
endgenerate
endmodule

module BUF (A,Y);
output  Y;
input   A;
wire    mid;
INV u_inv1 (.A(A), .Y(mid));
INV u_inv2 (.A(mid), .Y(Y));
endmodule

module BUF_N #(parameter WIDTH = 1) (A, Y);
input  [WIDTH-1:0] A;
output [WIDTH-1:0] Y;
genvar i;
generate
    for (i=0; i<WIDTH; i=i+1) begin : blk_buf
        BUF u_buf (.A(A[i]), .Y(Y[i]));
    end
endgenerate
endmodule

module MUX21_N #(parameter WIDTH = 1) (A1, A2, S0, Y);
input  [WIDTH-1:0] A1;
input  [WIDTH-1:0] A2;
input              S0;
output [WIDTH-1:0] Y;
genvar i;
generate
    for (i=0; i<WIDTH; i=i+1) begin : mux
        MUX21 u_mux21 (.A1(A1[i]), .A2(A2[i]), .S0(S0), .Y(Y[i]));
    end
endgenerate
endmodule

/////////////////////////////////////////////////////////////////

module EQZERO8 (A, Y);
input  [7:0] A;
output       Y;
wire        w0, w1, w2;
NOR3 u_nor0 (.A1(A[0]), .A2(A[1]), .A3(A[2]), .Y(w0));
NOR3 u_nor1 (.A1(A[3]), .A2(A[4]), .A3(A[5]), .Y(w1));
NOR2 u_nor2 (.A1(A[6]), .A2(A[7]), .Y(w2));
AND3 u_and0 (.A1(w0), .A2(w1), .A3(w2), .Y(Y));
endmodule

// 8-bit decrementer with parallel-prefix OR carry (a + 8'hFF).

module DEC8_FAST (A, Y);
input  [7:0] A;
output [7:0] Y;

wire        nz;
wire        nz0;
wire        nz1;
wire        nz2;
wire [7:0] y_dec;
wire [6:0] s1;
wire [5:0] s2;
wire [2:0] s3;

// stage 1: distance-1 prefix OR
OR2 u_or1_0 (.A1(A[1]), .A2(A[0]), .Y(s1[0])); //@
OR2 u_or2_1 (.A1(A[2]), .A2(A[1]), .Y(s1[1]));
OR2 u_or3_2 (.A1(A[3]), .A2(A[2]), .Y(s1[2]));
OR2 u_or4_3 (.A1(A[4]), .A2(A[3]), .Y(s1[3]));
OR2 u_or5_4 (.A1(A[5]), .A2(A[4]), .Y(s1[4]));
OR2 u_or6_5 (.A1(A[6]), .A2(A[5]), .Y(s1[5]));
OR2 u_or7_6 (.A1(A[7]), .A2(A[6]), .Y(s1[6]));

// stage 2: distance-2 prefix OR
OR2 u_or2_0 (.A1(s1[1]), .A2(A[0]), .Y(s2[0])); //@
OR2 u_or3_0 (.A1(s1[2]), .A2(s1[0]), .Y(s2[1])); //@
OR2 u_or4_1 (.A1(s1[3]), .A2(s1[1]), .Y(s2[2]));
OR2 u_or5_2 (.A1(s1[4]), .A2(s1[2]), .Y(s2[3]));
OR2 u_or6_3 (.A1(s1[5]), .A2(s1[3]), .Y(s2[4]));
OR2 u_or7_4 (.A1(s1[6]), .A2(s1[4]), .Y(s2[5]));

// stage 3: distance-4 prefix OR
OR2 u_or4_0 (.A1(s2[2]), .A2(A[0]), .Y(s3[0])); //@
OR2 u_or5_0 (.A1(s2[3]), .A2(s1[0]), .Y(s3[1])); //@
OR2 u_or6_0 (.A1(s2[4]), .A2(s2[0]), .Y(s3[2])); //@
// OR2 u_or3_7 (.A1(s2[5]), .A2(s2[1]), .Y(s3[3]));

// sum = ~A ^ c = XNOR(A, c)
XNOR2 u_xnor0 (.A1(A[0]), .A2(1'b0), .Y(y_dec[0]));
XNOR2 u_xnor1 (.A1(A[1]), .A2(A[0]), .Y(y_dec[1]));
XNOR2 u_xnor2 (.A1(A[2]), .A2(s1[0]), .Y(y_dec[2]));
XNOR2 u_xnor3 (.A1(A[3]), .A2(s2[0]), .Y(y_dec[3]));
XNOR2 u_xnor4 (.A1(A[4]), .A2(s2[1]), .Y(y_dec[4]));
XNOR2 u_xnor5 (.A1(A[5]), .A2(s3[0]), .Y(y_dec[5]));
XNOR2 u_xnor6 (.A1(A[6]), .A2(s3[1]), .Y(y_dec[6]));
XNOR2 u_xnor7 (.A1(A[7]), .A2(s3[2]), .Y(y_dec[7]));

// saturate at 0
NOR3 u_or_nz0 (.A1(A[0]), .A2(A[1]), .A3(A[2]), .Y(nz0));
NOR3 u_or_nz1 (.A1(A[3]), .A2(A[4]), .A3(A[5]), .Y(nz1));
NOR2 u_or_nz2 (.A1(A[6]), .A2(A[7]), .Y(nz2));
NAND3 u_or_nz3 (.A1(nz0), .A2(nz1), .A3(nz2), .Y(nz));

MUX21_N #(.WIDTH(8)) u_sat_mux (.A1(y_dec), .A2(8'h00), .S0(nz), .Y(Y));
endmodule

module EQ15_FAST (A, B, Y);
input  [14:0] A;
input  [14:0] B;
wire   [14:0] w;
output        Y;

wire w0, w1, w2, w3, w4, w5, w6;
genvar i;
generate
    for (i = 0; i < 15; i = i + 1) begin : gen_eqxor
        XOR2 u_xor (.A1(A[i]), .A2(B[i]), .Y (w[i]));
    end
endgenerate

NOR3 u_nor0 (.A1(w[0]), .A2(w[1]), .A3(w[2]), .Y(w0));
NOR3 u_nor1 (.A1(w[3]), .A2(w[4]), .A3(w[5]), .Y(w1));
NOR3 u_nor2 (.A1(w[6]), .A2(w[7]), .A3(w[8]), .Y(w2));
NOR3 u_nor3 (.A1(w[9]), .A2(w[10]), .A3(w[11]), .Y(w3));
NOR3 u_nor4 (.A1(w[12]), .A2(w[13]), .A3(w[14]), .Y(w4));

NAND3 u_nand0 (.A1(w0), .A2(w1), .A3(w2), .Y(w5));
NAND2 u_nand1 (.A1(w3), .A2(w4), .Y(w6));
NOR2  u_nor5 (.A1(w5), .A2(w6), .Y(Y));

endmodule
