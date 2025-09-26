import torch
from ben2 import AutoModel
from PIL import Image
from IPython.display import display

device = torch.device('cuda' if torch.cuda.is_available() else 'cpu')

model = AutoModel.from_pretrained("PramaLLC/BEN2")
model.to(device).eval()  # 将模型移动到指定设备并设置为评估模式

video_path = "/root/nv.mp4"# 你需要处理的视频路径
model.segment_video(
    video_path= video_path,
    output_path="/root/output_videos", # 输出的视频路径
    fps=0, # 如果设置为0，CV2将检测原始视频中的fps。缺省值为0。
    refine_foreground=False,  #细化前景是一个提取后处理步骤，增加了推理时间，但可以改善消光边缘。默认值为False。
    batch=12,  # 默认12 4090显卡可以扛得住
    print_frames_processed=True,  #告诉你哪个帧正在被处理。默认值为True。
    webm = False, # 这将输出一个alpha层视频，但当webm为false时，默认为mp4。默认值为False。
    rgb_value= (0, 255, 0) # 如果你不使用webm，只有当webm为False时，这将是结果背景的RGB值。默认值是绿色背景（0,255,0）。
 )

print("完成处理")