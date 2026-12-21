# Spiking networks for event streams

The [motion classifier](../../README.md) bins events into 128 inputs and processes them with 32 hidden neurons and six outputs. The figures below come from research slides and illustrate related approaches. Their training curves, hardware configurations and MNIST scores belong to the examples shown.

## From video to events

![Four stages from video conversion and dataset validation to SNN training, FPGA implementation and evaluation](workflow.jpg)

Converting video into events provides a way to test models before connecting a camera. The workflow separates conversion quality from classifier accuracy and hardware power consumption.

## Feedforward network

![Flattened spikes pass through dense hidden and output layers with second-order LIF neurons](feedforward.jpg)

This is the closest match to the [SNN core](../../rtl/snn/snn_core.v). Each layer combines incoming spikes with stored synaptic current and membrane voltage. The state persists across timesteps even though connections run forward.

## Spiking UniFormer

![Patch and position embeddings followed by local convolution and global spiking self-attention](uniformer.jpg)

UniFormer retains spatial structure by grouping inputs into patches. Local blocks combine nearby features, while global attention relates distant patches using binary query, key and value vectors.

## Training curves

![ClearML development and training curves for accuracy, F1, loss, precision and recall](training.jpg)

The slide describes supervised training with backpropagation through time and Adam. Training metrics level off while development metrics fluctuate, which makes development F1 useful for comparing checkpoints.

## Recurrent hardware

![UART spike reader, control unit, weight ROMs, state RAMs, LIF neurons and output decoder](recurrent.jpg)

The recurrent design stores weights in 4-bit ROM and membrane voltages in 8-bit RAM. The motion classifier uses 8-bit weights and 16-bit state.

## MNIST quantization and control

![MNIST model size and accuracy by bit width alongside the controller states from idle through prediction](mnist.jpg)

In this MNIST example, moving from 32 to 4 bits cuts weight storage from 357,600 to 44,700 bytes. Accuracy falls by 0.34 percentage points, from 96.69% to 96.35%. At 2 bits it drops to 30.84%.
