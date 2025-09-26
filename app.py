import gradio as gr
import torch
from PIL import Image
import os
from datetime import datetime
import uuid
import numpy as np
import cv2
import time
import threading
import psutil

# 从本地文件导入
from ben_base import BEN_Base
try:
    from ben2 import AutoModel
except ImportError:
    print("Warning: AutoModel not available, will use local model only")

# 设置设备
device = torch.device('cuda' if torch.cuda.is_available() else 'cpu')

# 全局变量
model = None
model_loaded = False
current_task = None
task_progress = {"current": 0, "total": 0, "status": ""}

def load_model():
    """异步加载模型"""
    global model, model_loaded
    try:
        model = BEN_Base().to(device).eval()
        model.loadcheckpoints("./models/BEN2_Base.pth")
        model_loaded = True
        print("模型已从本地检查点 BEN2_Base.pth 加载。")
        return "✅ 模型加载成功"
    except Exception as e:
        print(f"尝试从本地检查点加载模型失败: {e}")
        print("尝试从 Hugging Face 加载模型...")
        try:
            if 'AutoModel' in globals():
                model = AutoModel.from_pretrained("PramaLLC/BEN2").to(device).eval()
                model_loaded = True
                print("模型已从 Hugging Face 加载。")
                return "✅ 模型从Hugging Face加载成功"
            else:
                raise ImportError("AutoModel not available")
        except Exception as e_hf:
            print(f"从 Hugging Face 加载模型也失败: {e_hf}")
            return f"❌ 模型加载失败: {e_hf}"

def get_system_info():
    """获取系统信息"""
    cpu_percent = psutil.cpu_percent(interval=1)
    memory = psutil.virtual_memory()
    disk = psutil.disk_usage('/')

    gpu_info = "N/A"
    if torch.cuda.is_available():
        gpu_memory = torch.cuda.get_device_properties(0).total_memory / 1024**3
        gpu_used = torch.cuda.memory_allocated(0) / 1024**3
        gpu_info = f"GPU: {gpu_used:.1f}GB / {gpu_memory:.1f}GB"

    return {
        "cpu": f"CPU: {cpu_percent:.1f}%",
        "memory": f"内存: {memory.percent:.1f}% ({memory.used//1024**3}GB/{memory.total//1024**3}GB)",
        "disk": f"磁盘: {disk.percent:.1f}% ({disk.used//1024**3}GB/{disk.total//1024**3}GB)",
        "gpu": gpu_info
    }

# 创建输出目录
OUTPUTS_DIR = "outputs"
os.makedirs(OUTPUTS_DIR, exist_ok=True)

def generate_unique_filename(base_filename):
    """生成唯一文件名"""
    timestamp = datetime.now().strftime("%Y%m%d_%H%M%S")
    unique_id = str(uuid.uuid4())[:8]
    name, ext = os.path.splitext(os.path.basename(base_filename))
    return f"{timestamp}_{unique_id}_{name}{ext}"

def update_progress(current, total, status):
    """更新进度"""
    global task_progress
    task_progress = {"current": current, "total": total, "status": status}

@torch.inference_mode()
@torch.autocast(device_type="cuda", dtype=torch.float16)
def process_image(input_image_np, refine_foreground, progress=gr.Progress()):
    """处理单张图片"""
    global model_loaded, model

    if not model_loaded:
        return None, "❌ 模型尚未加载完成，请等待...", get_system_info()

    if input_image_np is None:
        return None, "⚠️ 请先上传一张图片！", get_system_info()

    try:
        progress(0, desc="开始处理图片...")

        # 将 numpy 数组转换为 PIL.Image
        pil_image = Image.fromarray(input_image_np.astype(np.uint8))
        progress(0.3, desc="图片预处理完成...")

        # 调用 BEN2 模型推理
        foreground_image = model.inference(pil_image, refine_foreground=refine_foreground)
        progress(0.8, desc="模型推理完成...")

        # 保存输出图像
        original_filename = "processed_image.png"
        output_filename = generate_unique_filename(original_filename)
        output_path = os.path.join(OUTPUTS_DIR, output_filename)
        foreground_image.save(output_path)
        progress(1.0, desc="图片处理完成！")

        return output_path, "✅ 图片处理完成！", get_system_info()

    except Exception as e:
        return None, f"❌ 图片处理失败: {str(e)}", get_system_info()

@torch.inference_mode()
@torch.autocast(device_type="cuda", dtype=torch.float16)
def process_video(input_video_path, refine_foreground, output_format, rgb_background_color_hex, progress=gr.Progress()):
    """处理视频"""
    global model_loaded, model

    if not model_loaded:
        return None, "❌ 模型尚未加载完成，请等待...", get_system_info()

    if input_video_path is None:
        return None, "⚠️ 请先上传一个视频文件！", get_system_info()

    try:
        progress(0, desc="开始处理视频...")

        # 解析RGB颜色
        rgb_value = tuple(int(rgb_background_color_hex[i:i+2], 16) for i in (1, 3, 5))
        is_webm = (output_format == "WebM (带透明度)")

        # 创建输出目录
        video_output_sub_dir = os.path.join(OUTPUTS_DIR, generate_unique_filename("video_output"))
        os.makedirs(video_output_sub_dir, exist_ok=True)
        progress(0.1, desc="准备视频处理...")

        # 处理视频
        model.segment_video(
            video_path=input_video_path,
            output_path=video_output_sub_dir,
            refine_foreground=refine_foreground,
            webm=is_webm,
            rgb_value=rgb_value,
            fps=0,
            batch=1,
            print_frames_processed=True
        )
        progress(0.9, desc="视频处理完成，准备输出...")

        # 查找输出文件
        output_video_filename_with_audio = os.path.join(video_output_sub_dir, "foreground_output_with_audio.mp4")
        if not is_webm and os.path.exists(output_video_filename_with_audio):
            output_video_path = output_video_filename_with_audio
        else:
            output_video_path = os.path.join(video_output_sub_dir, "foreground.webm" if is_webm else "foreground.mp4")

        if not os.path.exists(output_video_path):
            return None, f"❌ 视频处理成功，但未找到输出文件: {output_video_path}", get_system_info()

        progress(1.0, desc="视频处理完成！")
        return output_video_path, "✅ 视频处理完成！", get_system_info()

    except Exception as e:
        return None, f"❌ 视频处理失败: {str(e)}", get_system_info()

def get_examples():
    """获取示例图片"""
    examples = []
    if os.path.exists("image1.jpg"):
        examples.append(["image1.jpg", False])
    return examples

# 自定义CSS样式
custom_css = """
/* 主题色彩 */
:root {
    --primary-color: #6366f1;
    --primary-light: #818cf8;
    --primary-dark: #4f46e5;
    --secondary-color: #06b6d4;
    --success-color: #10b981;
    --warning-color: #f59e0b;
    --error-color: #ef4444;
    --background-color: #f8fafc;
    --surface-color: #ffffff;
    --text-primary: #1e293b;
    --text-secondary: #64748b;
    --border-color: #e2e8f0;
    --shadow: 0 4px 6px -1px rgba(0, 0, 0, 0.1);
}

/* 全局样式 */
.gradio-container {
    background: linear-gradient(135deg, #667eea 0%, #764ba2 100%) !important;
    min-height: 100vh;
}

.main-container {
    background: var(--surface-color);
    border-radius: 16px;
    box-shadow: var(--shadow);
    margin: 20px;
    padding: 0;
    overflow: hidden;
}

/* 标题样式 */
.title-section {
    background: linear-gradient(135deg, var(--primary-color) 0%, var(--secondary-color) 100%);
    color: white;
    padding: 2rem;
    text-align: center;
    margin: 0;
}

.title-section h1 {
    font-size: 2.5rem;
    font-weight: 700;
    margin: 0 0 0.5rem 0;
    text-shadow: 0 2px 4px rgba(0,0,0,0.3);
}

.title-section p {
    font-size: 1.1rem;
    opacity: 0.9;
    margin: 0;
}

/* 系统信息面板 */
.system-info {
    background: linear-gradient(135deg, #f1f5f9 0%, #e2e8f0 100%);
    border-radius: 12px;
    padding: 1rem;
    margin: 1rem;
    border: 1px solid var(--border-color);
}

/* 卡片样式 */
.processing-card {
    background: var(--surface-color);
    border-radius: 12px;
    padding: 1.5rem;
    margin: 1rem;
    box-shadow: 0 2px 8px rgba(0,0,0,0.1);
    border: 1px solid var(--border-color);
}

/* 按钮样式 */
.primary-button {
    background: linear-gradient(135deg, var(--primary-color) 0%, var(--primary-light) 100%) !important;
    border: none !important;
    border-radius: 8px !important;
    color: white !important;
    font-weight: 600 !important;
    padding: 12px 24px !important;
    transition: all 0.3s ease !important;
    box-shadow: 0 2px 4px rgba(99, 102, 241, 0.3) !important;
}

.primary-button:hover {
    transform: translateY(-2px) !important;
    box-shadow: 0 4px 12px rgba(99, 102, 241, 0.4) !important;
}

/* 选项卡样式 */
.tab-nav button {
    border-radius: 8px 8px 0 0 !important;
    font-weight: 600 !important;
    transition: all 0.3s ease !important;
}

.tab-nav button.selected {
    background: linear-gradient(135deg, var(--primary-color) 0%, var(--primary-light) 100%) !important;
    color: white !important;
}

/* 输入组件样式 */
.input-component {
    border-radius: 8px !important;
    border: 2px solid var(--border-color) !important;
    transition: border-color 0.3s ease !important;
}

.input-component:focus {
    border-color: var(--primary-color) !important;
    box-shadow: 0 0 0 3px rgba(99, 102, 241, 0.1) !important;
}

/* 状态消息样式 */
.status-success {
    color: var(--success-color) !important;
    font-weight: 600 !important;
}

.status-error {
    color: var(--error-color) !important;
    font-weight: 600 !important;
}

.status-warning {
    color: var(--warning-color) !important;
    font-weight: 600 !important;
}

/* 进度条样式 */
.progress-container {
    background: var(--background-color);
    border-radius: 8px;
    padding: 1rem;
    margin: 1rem 0;
}

/* 响应式设计 */
@media (max-width: 768px) {
    .title-section h1 {
        font-size: 2rem;
    }

    .main-container {
        margin: 10px;
    }

    .processing-card {
        margin: 0.5rem;
        padding: 1rem;
    }
}
"""

# 启动时异步加载模型
load_status = load_model()

# 创建 Gradio 界面
with gr.Blocks(css=custom_css, title="BEN2 - 智能背景擦除工具", theme=gr.themes.Soft()) as demo:

    # 标题区域
    with gr.Column(elem_classes="main-container"):
        gr.HTML("""
        <div class="title-section">
            <h1>🎨 BEN2 智能背景擦除工具</h1>
            <p>基于深度学习的高精度图像和视频背景移除解决方案</p>
            <p>汉化二次开发 by科哥 bug反馈微信：312088415</p>
        </div>
        """)

        # 系统信息面板
        with gr.Row():
            system_info_display = gr.JSON(
                label="🖥️ 系统状态监控",
                value=get_system_info(),
                elem_classes="system-info"
            )

        # 主要功能选项卡
        with gr.Tabs() as main_tabs:

            # 图片处理选项卡
            with gr.Tab("📸 图片处理", elem_id="image-tab"):
                with gr.Row(elem_classes="processing-card"):
                    with gr.Column(scale=1):
                        gr.Markdown("### 📤 上传图片")
                        image_input = gr.Image(
                            type="numpy",
                            label="拖拽或点击上传图片",
                            elem_classes="input-component"
                        )

                        with gr.Accordion("🛠️ 高级选项", open=False):
                            image_refine_checkbox = gr.Checkbox(
                                label="🎯 精细化处理",
                                value=False,
                                info="启用边缘优化，提升抠图质量（耗时更长）"
                            )

                        image_button = gr.Button(
                            "🚀 开始处理",
                            variant="primary",
                            elem_classes="primary-button"
                        )

                        # 示例图片
                        if get_examples():
                            gr.Examples(
                                examples=get_examples(),
                                inputs=[image_input, image_refine_checkbox],
                                label="💡 示例图片"
                            )

                    with gr.Column(scale=1):
                        gr.Markdown("### 📥 处理结果")
                        image_output = gr.Image(
                            label="处理后的前景图片",
                            type="filepath",
                            interactive=False,
                            elem_classes="input-component"
                        )
                        image_status_text = gr.Textbox(
                            label="📊 处理状态",
                            interactive=False,
                            elem_classes="input-component"
                        )

            # 视频处理选项卡
            with gr.Tab("🎬 视频处理", elem_id="video-tab"):
                with gr.Row(elem_classes="processing-card"):
                    with gr.Column(scale=1):
                        gr.Markdown("### 📤 上传视频")
                        video_input = gr.Video(
                            label="拖拽或点击上传视频",
                            elem_classes="input-component"
                        )

                        with gr.Accordion("🛠️ 处理设置", open=True):
                            video_refine_checkbox = gr.Checkbox(
                                label="🎯 精细化处理",
                                value=False,
                                info="启用边缘优化，提升抠图质量（大幅增加处理时间）"
                            )

                            video_output_format = gr.Radio(
                                choices=["WebM (带透明度)", "MP4 (带背景色)"],
                                label="🎨 输出格式",
                                value="MP4 (带背景色)",
                                info="WebM支持透明背景，MP4需要指定背景色"
                            )

                            video_rgb_color_picker = gr.ColorPicker(
                                label="🌈 背景颜色 (MP4格式)",
                                value="#00FF00",
                                info="仅在MP4格式下生效"
                            )

                        video_button = gr.Button(
                            "🎬 开始处理",
                            variant="primary",
                            elem_classes="primary-button"
                        )

                    with gr.Column(scale=1):
                        gr.Markdown("### 📥 处理结果")
                        video_output = gr.Video(
                            label="处理后的前景视频",
                            interactive=False,
                            elem_classes="input-component"
                        )
                        video_status_text = gr.Textbox(
                            label="📊 处理状态",
                            interactive=False,
                            elem_classes="input-component"
                        )

            # 帮助和信息选项卡
            with gr.Tab("ℹ️ 帮助信息", elem_id="help-tab"):
                with gr.Column(elem_classes="processing-card"):
                    gr.Markdown("""
                    ## 🎯 使用说明

                    ### 📸 图片处理
                    - **支持格式**: JPG, PNG, WEBP等常见图片格式
                    - **建议尺寸**: 1080p以下获得最佳性能
                    - **精细化处理**: 开启后边缘更平滑，但处理时间增加

                    ### 🎬 视频处理
                    - **支持格式**: MP4, AVI, MOV等常见视频格式
                    - **输出选项**:
                      - WebM: 支持透明背景，体积更小
                      - MP4: 兼容性更好，可自定义背景色
                    - **处理时间**: 取决于视频长度和分辨率

                    ## ⚡ 性能优化建议
                    - 使用GPU可显著加速处理速度
                    - 较大文件建议在空闲时间处理
                    - 精细化处理适用于要求高质量的场景

                    ## 📧 技术支持
                    - **开发者**: 科哥
                    - **微信**: 312088415
                    - **项目地址**: [GitHub](https://github.com/BEN2-AI)

                    ---

                    💡 **提示**: 首次启动需要加载模型，请耐心等待...
                    """)

        # 底部信息
        gr.HTML("""
        <div style="text-align: center; padding: 1rem; color: #64748b; border-top: 1px solid #e2e8f0; margin-top: 2rem;">
            <p>🚀 Powered by BEN2 AI Model | 💻 Enhanced WebUI by 科哥</p>
            <p>⚡ 高性能 | 🎨 智能处理 | 🛡️ 隐私安全</p>
        </div>
        """)

    # 事件绑定
    image_button.click(
        fn=process_image,
        inputs=[image_input, image_refine_checkbox],
        outputs=[image_output, image_status_text, system_info_display],
        show_progress=True
    )

    video_button.click(
        fn=process_video,
        inputs=[video_input, video_refine_checkbox, video_output_format, video_rgb_color_picker],
        outputs=[video_output, video_status_text, system_info_display],
        show_progress=True
    )

    # 定时更新系统信息
    demo.load(
        fn=lambda: get_system_info(),
        outputs=system_info_display
    )

    # 使用定时器更新系统信息
    def update_system_info():
        while True:
            time.sleep(5)
            # 这个功能在生产环境中可以通过客户端JavaScript实现

    # 注释掉自动更新，避免兼容性问题
    # import threading
    # threading.Thread(target=update_system_info, daemon=True).start()

if __name__ == "__main__":
    # 启动应用
    print(f"模型加载状态: {load_status}")
    print(f"设备: {device}")
    print("=" * 50)
    print("🚀 启动 BEN2 智能背景擦除工具")
    print("📱 访问地址: http://localhost:7860")
    print("⚡ 支持图片和视频背景移除")
    print("=" * 50)

    demo.launch(
        server_port=7860,
        show_api=False,
        share=False,
        inbrowser=True
    )