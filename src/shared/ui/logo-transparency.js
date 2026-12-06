export async function makeBlackLogoBackgroundTransparent(file) {
  const image = await createImageBitmap(file);
  const scale = Math.min(1, 1024 / Math.max(image.width, image.height));
  const canvas = document.createElement('canvas');
  const width = (canvas.width = Math.max(1, Math.round(image.width * scale)));
  const height = (canvas.height = Math.max(1, Math.round(image.height * scale)));
  const ctx = canvas.getContext('2d');
  ctx.drawImage(image, 0, 0, width, height);
  image.close();
  const pixels = ctx.getImageData(0, 0, width, height);
  const data = pixels.data;
  const visited = new Uint8Array(width * height);
  const queue = new Uint32Array(width * height);
  let size = 0;
  const add = (n) => {
    if (visited[n]) return;
    visited[n] = 1;
    const offset = n * 4;
    if (
      data[offset + 3] === 0 ||
      Math.max(data[offset], data[offset + 1], data[offset + 2]) <= 36
    ) {
      queue[size++] = n;
    }
  };
  for (let x = 0; x < width; x++) {
    add(x);
    add((height - 1) * width + x);
  }
  for (let y = 0; y < height; y++) {
    add(y * width);
    add(y * width + width - 1);
  }
  for (let i = 0; i < size; i++) {
    const n = queue[i];
    data[n * 4 + 3] = 0;
    if (n % width) add(n - 1);
    if (n % width < width - 1) add(n + 1);
    if (n >= width) add(n - width);
    if (n < width * (height - 1)) add(n + width);
  }
  ctx.putImageData(pixels, 0, 0);
  const png = await new Promise((resolve) => canvas.toBlob(resolve, 'image/png'));
  if (!png) throw new Error('Unable to encode logo');
  return png;
}
