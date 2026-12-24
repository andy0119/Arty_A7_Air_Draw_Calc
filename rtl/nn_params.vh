// 由 tools/train_digits.py 產生，請勿手動修改
localparam integer NN_C1 = 8;
localparam integer NN_C2 = 32;
localparam integer NN_FC = 32;
localparam integer NN_SH1 = 4;
localparam integer NN_SH2 = 7;
localparam integer NN_SH3 = 8;
localparam signed [31:0] NN_THR = 32'sd5447;       // 第一名與第二名差距太小就回報認不出來
